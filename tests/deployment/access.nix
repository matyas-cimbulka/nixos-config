{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring startupResources token extendHost withKey fixtureKey;
  access = guest "access";
  control = access.deployment.teleport-control-plane;
  teleport = access.virtualisation.oci-containers.containers.teleport-control-plane;
  enrolled = withKey "access";
  withoutEnrollment = overrides: let
    changed = extendHost overrides;
    vm = changed.guest "ingress";
  in !vm.services.teleport.enable
    && !(changed.host.sops.secrets ? ingress-teleport-enrollment-key)
    && !(vm.microvm.credentialFiles ? teleport-join-key)
    && !(lib.any (lib.hasPrefix "teleport-join-key:") changed.host.systemd.services."microvm@ingress".serviceConfig.LoadCredential)
    && lib.all (resource: resource.kind != "token" || resource.metadata.name != "ingress-node") changed.startupResources;
in
{
  flake.lib.deploymentTests.access = {
    control-plane-node-can-enroll = check "With its own key the access VM must join its own control plane as a node, outside the container."
      (let
        vm = enrolled.guest "access";
        node = vm.services.teleport;
        unit = vm.systemd.services.teleport;
      in node.enable && node.settings.ssh_service.enabled
        && node.settings.teleport.proxy_server == "${control.domain}:443"
        && node.settings.teleport.join_params == {
          method = "bound_keypair";
          token_name = "access-node";
          bound_keypair.static_key_path = "/run/credentials/teleport.service/teleport-join-key";
        }
        && lib.any (volume: volume.mountPoint == "/var/lib/teleport") vm.microvm.volumes
        && builtins.elem "/var/lib/teleport" unit.unitConfig.RequiresMountsFor
        && !(builtins.elem "docker-teleport-control-plane.service" unit.requires)
        && (enrolled.token "access").spec.bound_keypair.onboarding.initial_public_key == fixtureKey);
    enrollment-key-wiring = enrolled.credentialWiring {
      vm = "access"; service = "teleport"; name = "teleport-join-key";
      source = enrolled.host.sops.secrets.access-teleport-enrollment-key.path;
      consumedPaths = [ (enrolled.guest "access").services.teleport.settings.teleport.join_params.bound_keypair.static_key_path ];
    };
    missing-key-leaves-agent-off = check "A VM without a public key must have no agent, token or enrollment secret."
      (withoutEnrollment { deployment.teleportEnrollmentPublicKeys.ingress = lib.mkForce null; });
    disabled-agent-does-not-forward-enrollment-key = check "Disabling a VM's agent must remove its enrollment wiring, even with a public key configured."
      (withoutEnrollment { microvm.vms.ingress.config.services.teleport.enable = lib.mkForce false; });
    vms-without-keys-stay-off = check "The four VMs without a key in the secrets file must run no agent and get no token."
      (lib.all (name: !(guest name).services.teleport.enable
        && !(host.sops.secrets ? "${name}-teleport-enrollment-key")) [ "identity" "access" "matrix" "ai" ]);
    existing-keys-keep-their-names = check "Machines with an existing key must read it under its current name in the secrets file."
      (lib.genAttrs [ "jupiter" "dns" "ingress" "monitoring" ] (name: host.sops.secrets."${name}-teleport-enrollment-key".key) == {
        jupiter = "tycho-teleport-enrollment-key";
        dns = "anderson-teleport-enrollment-key";
        ingress = "behemoth-teleport-enrollment-key";
        monitoring = "thoth-teleport-enrollment-key";
      });
    teleport-declares-matyas-ssh-role = check "Matyas must be allowed to use the Unix login matyas on all enrolled SSH nodes."
      (builtins.elem {
        kind = "role";
        version = "v7";
        metadata.name = "matyas-ssh";
        spec.allow = { logins = [ "matyas" ]; node_labels."*" = "*"; };
      } startupResources);
    teleport-declares-matyas-role-assignments = check "Declare Matyas's existing roles, Grafana MCP dashboard edit access and AI gateway access without managing auth secrets."
      (builtins.filter (resource: resource.kind == "user") startupResources == [{
        kind = "user";
        version = "v2";
        metadata.name = "matyas";
        spec.roles = [ "editor" "auditor" "matyas-ssh" "grafana-mcp-repo" "ai-gateway" ];
      }]);
    enrolled-machines-match-their-tokens = check "Every machine with a key must match its startup token and keep a durable identity."
      (let
        nodeMatches = name: nodename: type: machine: let settings = machine.services.teleport.settings; in
          machine.services.teleport.enable
          && settings.teleport.nodename == nodename
          && settings.teleport.proxy_server == "${control.domain}:443"
          && settings.ssh_service.labels == { inherit type; }
          && settings.teleport.join_params.token_name == "${name}-node"
          && (token name).spec == {
            roles = if name == "monitoring" then [ "Node" "App" ] else [ "Node" ];
            join_method = "bound_keypair";
            bound_keypair = {
              onboarding.initial_public_key = host.deployment.teleportEnrollmentPublicKeys.${name};
              recovery.mode = "insecure";
            };
          };
        vmMatches = name: let vm = guest name; in nodeMatches name "${name}.jupiter" "vm" vm
          && lib.any (volume: volume.mountPoint == "/var/lib/teleport") vm.microvm.volumes
          && credentialWiring {
            vm = name; service = "teleport"; name = "teleport-join-key";
            source = host.sops.secrets."${name}-teleport-enrollment-key".path;
            consumedPaths = [ vm.services.teleport.settings.teleport.join_params.bound_keypair.static_key_path ];
          };
        jupiterKey = host.sops.secrets.jupiter-teleport-enrollment-key.path;
      in lib.all vmMatches [ "dns" "ingress" "monitoring" ] && nodeMatches "jupiter" "jupiter" "server" host
        && builtins.elem "teleport-join-key:${jupiterKey}" host.systemd.services.teleport.serviceConfig.LoadCredential
        && host.services.teleport.settings.teleport.join_params.bound_keypair.static_key_path == "/run/credentials/teleport.service/teleport-join-key"
        && builtins.elem "sops-install-secrets.service" host.systemd.services.teleport.after);
    startup-resources-are-applied = check "The control plane must apply its declared resources on every start."
      (builtins.elem "--apply-on-startup=/etc/teleport/enrollment.json" teleport.cmd);
    publishes-only-the-proxy = check "Teleport must publish only its TLS proxy port, without turning TLS off."
      (control.domain == "teleport.cimbulka.net" && teleport.ports == [ "3080:3080" ]
        && !(builtins.elem "--insecure-no-tls" teleport.cmd));
    state-has-its-own-volume = check "Teleport's cluster state must persist outside Docker's image store."
      (builtins.elem "/var/lib/teleport-control-plane:/var/lib/teleport" teleport.volumes
        && lib.any (volume: volume.mountPoint == "/var/lib/teleport-control-plane") access.microvm.volumes);
    origin-certificate-wiring = lib.all (file: credentialWiring {
      vm = "access"; service = teleport.serviceName; name = "teleport-origin-${file}.pem";
      source = "/var/lib/teleport-origin-tls/${file}.pem";
      consumedPaths = lib.splitString " " access.systemd.services.${teleport.serviceName}.preStart;
    }) [ "cert" "key" ];
    origin-certificate-exists-before-vms = check "Jupiter must create the origin certificate once, before the VMs that read it start."
      (let unit = host.systemd.services.teleport-origin-tls; in
        unit.serviceConfig.StateDirectory == "teleport-origin-tls" && unit.serviceConfig.StateDirectoryMode == "0700"
        && lib.hasInfix "subjectAltName=DNS:${control.domain}" unit.script
        && lib.hasInfix "! -s cert.pem" unit.script
        && lib.all (vm: builtins.elem "teleport-origin-tls.service" host.systemd.services."microvm@${vm}".after
          && builtins.elem "teleport-origin-tls.service" host.systemd.services."microvm@${vm}".wants) [ "access" "ingress" ]);
  };
}
