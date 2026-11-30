{ config, deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring;
  vm = guest "donnager";
  fixtureKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILRrD9u9iWKpWBbFj4gL+KgQF7jCKfVkLGXc3N2QvIAR";
  enrolled = import ./helpers.nix {
    inherit lib;
    host = (config.flake.nixosConfigurations.tycho.extendModules {
      modules = [{ deployment.teleportEnrollmentPublicKeys.donnager = lib.mkForce fixtureKey; }];
    }).config;
  };
  node = enrolled.guest "donnager";
  control = (enrolled.guest "behemoth").deployment.teleport-control-plane;
  withoutPersonalAgent = import ./helpers.nix {
    inherit lib;
    host = (config.flake.nixosConfigurations.tycho.extendModules {
      modules = [{ deployment.enablePersonalSandboxSshAgent = lib.mkForce false; }];
    }).config;
  };
  agentKey = "sandbox-personal-github-key";
in
{
  flake.lib.deploymentTests.donnager = {
    opensandbox-local-kata = check "Donnager must serve loopback-only OpenSandbox with Kata and preload its local dev image."
      (let
        server = vm.virtualisation.oci-containers.containers.opensandbox or {};
        settings = builtins.fromTOML (builtins.readFile vm.environment.etc."opensandbox/config.toml".source);
      in (server.autoStart or false) && settings.server.host == "127.0.0.1"
        && settings.docker.publish_host == "127.0.0.1" && settings.docker.host_ip == "127.0.0.1"
        && settings.runtime.type == "docker" && settings.secure_runtime.type == "kata"
        && vm.virtualisation.docker.daemon.settings.runtimes ? ${settings.secure_runtime.docker_runtime}
        && settings.storage.allowed_host_paths == [ "/var/lib/opensandbox/workspaces" ]
        && !(settings.server ? api_key) && server.environmentFiles != []
        && builtins.elem "opensandbox-prepare.service" vm.systemd.services.docker-opensandbox.requires
        && lib.hasInfix (builtins.unsafeDiscardStringContext (toString config.flake.packages.x86_64-linux.opensandbox-dev)) vm.systemd.services.opensandbox-prepare.script
        && lib.any (v: v.mountPoint == "/var/lib/opensandbox") vm.microvm.volumes
        && !(builtins.elem "docker" vm.users.users.matyas.extraGroups));
    personal-sandbox-image = check "Donnager must publish and preload the personal image separately from the baseline image."
      (let
        image = vm.deployment.opensandbox.images.personal or null;
        marker = vm.environment.etc."opensandbox/personal-image".text or null;
      in image != null && marker == "${image.imageName}:${image.imageTag}\n"
        && marker != vm.environment.etc."opensandbox/dev-image".text
        && lib.hasInfix (builtins.unsafeDiscardStringContext (toString image)) vm.systemd.services.opensandbox-prepare.script);
    sandbox-terminal-defaults = check "Donnager's sandbox images must supply a TERM fallback and a terminfo search path."
      (lib.all (image: let env = image.imageConfig.Env or []; in
        builtins.elem "TERM=xterm-256color" env && builtins.elem "TERMINFO_DIRS=/share/terminfo" env)
        (lib.attrValues vm.deployment.opensandbox.images));
    personal-sandbox-teleport-launcher = check "Donnager must publish both the operator and privileged enrollment commands, wired to Teleport."
      (let
        enrollment = vm.deployment.opensandbox.personalTeleport or {};
        packages = map lib.getName vm.environment.systemPackages;
      in (enrollment.proxyServer or null) == vm.deployment.teleport-node.proxyServer
        && (enrollment.issuerUrl or null) == "https://behemoth.internal.cimbulka.net:9443"
        && builtins.elem "osb-personal" packages);
    personal-sandbox-machine-credentials = check "Tycho must wire generated credentials to the Donnager client and Behemoth issuer."
      (let
        broker = guest "behemoth";
        name = "sandbox-enrollment-pki";
        wired = machine: credential:
          let unit = host.systemd.services."microvm@${machine}"; in
          builtins.elem "${name}.service" unit.requires
          && builtins.elem "${name}.service" unit.after
          && lib.any (lib.hasPrefix "${credential}:/run/${name}/") unit.serviceConfig.LoadCredential
          && (guest machine).microvm.credentialFiles.${credential} == "/run/credentials/microvm@${machine}.service/${credential}";
        clientCredentials = [ "sandbox-issuer-ca" "sandbox-runner-cert" "sandbox-runner-key" ];
        issuerCredentials = [ "sandbox-issuer-ca" "sandbox-issuer-cert" "sandbox-issuer-key" ];
      in host.systemd.services ? ${name}
        && lib.all (wired "donnager") clientCredentials && lib.all (wired "behemoth") issuerCredentials
        && broker.systemd.services.sandbox-token-issuer.serviceConfig.ImportCredential == issuerCredentials
        && builtins.elem 9443 broker.networking.firewall.interfaces.lan0.allowedTCPPorts);
    personal-agent-enabled = check "Tycho must enable Donnager's personal sandbox SSH agent."
      vm.deployment.opensandbox.sshAgent.enable;
    personal-agent-opt-in = check "Without opt-in, Donnager must not start the agent or request its key."
      (let disabled = withoutPersonalAgent.guest "donnager"; in
        !(disabled.systemd.services ? sandbox-ssh-agent) && !(disabled.systemd.sockets ? sandbox-ssh-agent)
        && !(builtins.hasAttr agentKey withoutPersonalAgent.host.sops.secrets)
        && !(builtins.hasAttr agentKey disabled.microvm.credentialFiles));
    personal-agent-local-socket = check "The personal agent must use a local socket restricted to its service account."
      (let
        socket = vm.systemd.sockets.sandbox-ssh-agent;
        service = vm.systemd.services.sandbox-ssh-agent;
      in socket.listenStreams == [ "/run/sandbox-ssh-agent/agent.sock" ]
        && socket.socketConfig.SocketMode == "0600"
        && socket.socketConfig.SocketUser == service.serviceConfig.User
        && service.serviceConfig.User == "sandbox-ssh-agent"
        && service.environment.SSH_AUTH_SOCK == builtins.head socket.listenStreams
        && service.serviceConfig.PrivateNetwork
        && builtins.elem "sandbox-ssh-agent.socket" service.requires);
    personal-agent-credentials = check "One personal GitHub key must reach ssh-add through the trusted agent's systemd credentials."
      (let settings = vm.systemd.services.sandbox-ssh-agent.serviceConfig; in
        settings.ImportCredential == [ agentKey ] && builtins.length settings.ExecStartPost == 1
        && credentialWiring {
          vm = "donnager"; service = "sandbox-ssh-agent"; name = agentKey;
          source = host.sops.secrets.${agentKey}.path;
          formatPath = _: "%d/${agentKey}";
          consumedPaths = lib.splitString " " (builtins.head settings.ExecStartPost);
        });
    matyas-runs-osb-directly = check "Matyas must operate OpenSandbox directly without a separate sbx login."
      (!(vm.users.users ? sbx) && builtins.elem "opensandbox-operators" vm.users.users.matyas.extraGroups);
    tailnet-ssh = check "Donnager must auto-enroll as a persistent tailnet VM and accept Matyas over OpenSSH."
      (vm.services.tailscale.enable && builtins.elem "--advertise-tags=tag:vm" vm.services.tailscale.extraUpFlags
        && lib.any (v: v.mountPoint == "/var/lib/tailscale") vm.microvm.volumes
        && vm.services.openssh.enable && vm.services.openssh.openFirewall
        && builtins.elem "matyas" vm.services.openssh.settings.AllowUsers
        && vm.users.users.matyas.openssh.authorizedKeys.keys != []);
    wait-online-lan-ipv4 = check "Donnager must wait for LAN IPv4 without gating Tailscale enrollment on DNS readiness."
      (let wait = vm.systemd.network.wait-online; in wait.enable
        && builtins.elem "--interface=${vm.deployment.microvm.interfaceName}" wait.extraArgs
        && builtins.elem "--ipv4" wait.extraArgs && !(builtins.elem "--dns" wait.extraArgs));
    tailscale-credential = credentialWiring {
      vm = "donnager"; service = "tailscaled-autoconnect"; name = "tailscale-vm-oauth";
      source = host.sops.secrets.tailscale-vm-oauth.path;
      consumedPaths = [ vm.services.tailscale.authKeyFile ];
    };
    teleport-enrollment = check "With its own key Donnager must enroll as a persistent SSH node via Behemoth."
      (node.services.teleport.enable && node.services.teleport.settings.ssh_service.enabled == true
        && node.services.teleport.settings.teleport.proxy_server == "${control.domain}:443"
        && lib.any (v: v.mountPoint == "/var/lib/teleport") node.microvm.volumes
        && lib.any (r: r.kind == "token" && r.metadata.name == "donnager-node"
          && r.spec.roles == [ "Node" ] && r.spec.bound_keypair.onboarding.initial_public_key == fixtureKey) control.startupResources
        && node.services.teleport.settings.teleport.join_params.token_name == "donnager-node");
    teleport-credential = enrolled.credentialWiring {
      vm = "donnager"; service = "teleport"; name = "teleport-join-key";
      source = enrolled.host.sops.secrets.donnager-teleport-enrollment-key.path;
      consumedPaths = [ node.services.teleport.settings.teleport.join_params.bound_keypair.static_key_path ];
    };
  };
}
