{ config, deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring;
  vm = guest "donnager";
  fixtureKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILRrD9u9iWKpWBbFj4gL+KgQF7jCKfVkLGXc3N2QvIAR";
  enrolled = import ./helpers.nix {
    inherit lib;
    host = (config.flake.nixosConfigurations.jupiter.extendModules {
      modules = [{ deployment.teleportEnrollmentPublicKeys.donnager = lib.mkForce fixtureKey; }];
    }).config;
  };
  node = enrolled.guest "donnager";
  control = (enrolled.guest "behemoth").deployment.teleport-control-plane;
in
{
  flake.lib.deploymentTests.donnager = {
    opensandbox-retired = check "Donnager must run no OpenSandbox, Docker, Kata, or sandbox SSH agent, and Jupiter must not deliver the agent key."
      (let units = vm.systemd.services; in
        !(vm.deployment ? opensandbox) && !vm.virtualisation.docker.enable
        && !(units ? docker-opensandbox) && !(units ? opensandbox-prepare) && !(units ? sandbox-ssh-agent)
        && !(vm.systemd.sockets ? sandbox-ssh-agent)
        && !(builtins.elem "kata-runtime" (map lib.getName vm.environment.systemPackages))
        && !(builtins.elem "opensandbox-operators" vm.users.users.matyas.extraGroups)
        && !(lib.any (v: builtins.elem v.mountPoint [ "/var/lib/docker" "/var/lib/opensandbox" ]) vm.microvm.volumes)
        && !(host.sops.secrets ? sandbox-personal-github-key)
        && !(vm.microvm.credentialFiles ? sandbox-personal-github-key));
    sandbox-enrollment-retired = check "Jupiter must generate and forward no sandbox enrollment credentials, and Behemoth must run no sandbox token issuer."
      (let
        broker = guest "behemoth";
        sandboxCredential = lib.hasPrefix "sandbox-";
        forwarded = machine: lib.any sandboxCredential
          (builtins.attrNames (guest machine).microvm.credentialFiles
            ++ host.systemd.services."microvm@${machine}".serviceConfig.LoadCredential or []);
      in !(host.deployment ? enableSandboxTeleport) && !(host.systemd.services ? sandbox-enrollment-pki)
        && !(forwarded "donnager") && !(forwarded "behemoth")
        && !(broker.deployment.teleport-control-plane ? sandboxIssuer)
        && !(broker.systemd.services ? sandbox-token-issuer)
        && !(builtins.elem 9443 (broker.networking.firewall.interfaces.lan0.allowedTCPPorts or [])));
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
