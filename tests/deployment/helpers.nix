{ system, lib }:
rec {
  host = system.config;
  extendHost = overrides: import ./helpers.nix { system = system.extendModules { modules = [ overrides ]; }; inherit lib; };
  fixtureKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILRrD9u9iWKpWBbFj4gL+KgQF7jCKfVkLGXc3N2QvIAR";
  withKey = name: extendHost { deployment.teleportEnrollmentPublicKeys.${name} = lib.mkForce fixtureKey; };
  guest = name: host.microvm.vms.${name}.config.config;
  check = message: condition: assert lib.assertMsg condition message; true;
  sameMembers = left: right: lib.sort builtins.lessThan left == lib.sort builtins.lessThan right;
  tcpPorts = machine: interface: machine.networking.firewall.interfaces.${interface}.allowedTCPPorts or [];
  udpPorts = machine: interface: machine.networking.firewall.interfaces.${interface}.allowedUDPPorts or [];
  internalDomain = lib.head (lib.toList host.services.dnsmasq.settings.domain);
  internalHost = machine: "${machine.networking.hostName}.${internalDomain}";
  bridgeName = host.systemd.network.netdevs.microvm-br.netdevConfig.Name;
  bridgeAddress = lib.head (lib.splitString "/" (lib.head host.systemd.network.networks.microvm-br.addresses).Address);

  bridgeSubnet = "10.77.0.0/24";

  # The resources Teleport applies, as written to the manifest its container mounts.
  startupResources = let
    suffix = ":/etc/teleport/enrollment.json:ro";
    mount = lib.findFirst (lib.hasSuffix suffix) (throw "Missing startup manifest mount.")
      (guest "access").virtualisation.oci-containers.containers.teleport-control-plane.volumes;
  in map builtins.fromJSON (lib.splitString "\n---\n" (lib.removePrefix "---\n" (builtins.readFile (lib.removeSuffix suffix mount))));
  token = name: lib.findFirst (resource: resource.kind == "token" && resource.metadata.name == "${name}-node")
    (throw "Missing ${name}'s enrollment token.") startupResources;

  # Follows traces from a container through the VM's Alloy to Tempo.
  tracesReachTempo = machine: senderEndpoint:
    let
      inherit (machine.deployment.docker-proxy) gateway;
      monitoring = guest "monitoring";
      endpoint = "${internalHost monitoring}:${toString monitoring.deployment.tempo.otlpPort}";
      alloy = machine.environment.etc."alloy/traces.alloy".text;
    in check "Traces from ${machine.networking.hostName} must go through its Alloy to Tempo."
      (senderEndpoint == "http://${gateway}:4318/v1/traces"
        && lib.hasInfix "${gateway}:4318" alloy && lib.hasInfix (builtins.toJSON endpoint) alloy
        && builtins.elem monitoring.deployment.tempo.otlpPort (tcpPorts monitoring monitoring.deployment.microvm.interfaceName));

  # Names and source files are explicit test expectations. Read references only,
  # never decrypted files. formatPath handles Grafana's $__file{...} syntax.
  credentialWiring = { vm, service, name, source, consumedPaths, formatPath ? lib.id }:
    let
      machine = guest vm;
      vmService = host.systemd.services."microvm@${vm}";
      guestService = machine.systemd.services.${service};
      hostPath = "/run/credentials/microvm@${vm}.service/${name}";
      guestPath = "/run/credentials/${service}.service/${name}";
    in
    check "${vm}/${service}: credential ${name} must connect its host source, VM forwarding, import, consumer, and startup dependencies."
      (builtins.elem "${name}:${source}" (vmService.serviceConfig.LoadCredential or [])
        && (machine.microvm.credentialFiles.${name} or null) == hostPath
        && builtins.elem name (guestService.serviceConfig.ImportCredential or [])
        && builtins.elem (formatPath guestPath) consumedPaths
        && builtins.elem "sops-install-secrets.service" vmService.wants
        && builtins.elem "sops-install-secrets.service" vmService.after);

  job = machine: name: lib.findFirst
    (entry: entry.job_name == name)
    (throw "Deployment has no Prometheus job named ${name}.")
    machine.services.prometheus.scrapeConfigs;
  targets = machine: name: lib.concatMap (entry: entry.targets) (job machine name).static_configs;
  commandValue = prefix: flags: lib.removePrefix prefix
    (lib.findFirst (lib.hasPrefix prefix) (throw "Deployment command has no ${prefix} flag.") flags);
}
