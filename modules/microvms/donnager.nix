{ config, ... }:
let
  flake = config.flake;
in
{
  flake.modules.nixos.donnager = { config, lib, pkgs, ... }: {
    imports = with flake.modules.nixos; [ server-profile microvm-guest docker opensandbox tailscale-microvm teleport-node teleport-enrollment ];

    networking.hostName = "donnager";
    deployment = {
      microvm.interfaceName = "lan0";
      tailscale = {
        interfaces = [ config.deployment.microvm.interfaceName ];
        metricsInterfaces = [ config.deployment.microvm.interfaceName ];
      };
      opensandbox = {
        stateDirectory = "/var/lib/opensandbox";
        images = [ flake.packages.x86_64-linux.opensandbox-dev ];
      };
      teleport-node.labels.type = "vm";
      cadvisor.metricsInterface = config.deployment.microvm.interfaceName;
      alloy = {
        httpInterfaces = [ config.deployment.microvm.interfaceName ];
        lokiEndpoint = "http://thoth.internal.cimbulka.net:3100/loki/api/v1/push";
      };
    };
    systemd.network = {
      networks.lan.domains = [ "~internal.cimbulka.net" ];
      # The inherited --dns gate times out even when lookups succeed on the LAN.
      wait-online.extraArgs = lib.mkForce [ "--interface=${config.deployment.microvm.interfaceName}" "--ipv4" ];
    };

    microvm = {
      hypervisor = "qemu";
      cpu = "host";
      vcpu = 4;
      mem = 8192;
      interfaces = [{ type = "tap"; id = "vm-donnager"; mac = "02:00:00:00:00:04"; }];
      volumes = [
        { image = "donnager-opensandbox.img"; mountPoint = config.deployment.opensandbox.stateDirectory; size = 1024; }
        { image = "donnager-docker.img"; mountPoint = "/var/lib/docker"; size = 65536; }
      ] ++ lib.optional config.services.tailscale.enable {
        image = "donnager-tailscale.img"; mountPoint = "/var/lib/tailscale"; size = 128;
      } ++ lib.optional config.services.teleport.enable {
        image = "donnager-teleport-node.img"; mountPoint = "/var/lib/teleport"; size = 512;
      };
    };
    boot.kernelModules = [ "kvm-intel" "vhost_vsock" "vhost_net" "tun" ];
    virtualisation.docker.daemon.settings.runtimes.kata.runtimeType = "${pkgs.kata-runtime}/bin/containerd-shim-kata-v2";
    systemd.services.docker.unitConfig.RequiresMountsFor = [ "/var/lib/docker" ];
    users.users.matyas.extraGroups = [ "kvm" "opensandbox-operators" ];
    environment.etc."opensandbox/dev-image".text = let image = flake.packages.x86_64-linux.opensandbox-dev; in
      "${image.imageName}:${image.imageTag}\n";
    environment.systemPackages = [ pkgs.kata-runtime ];
    system.stateVersion = "26.05";
  };
}
