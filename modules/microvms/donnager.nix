{ config, ... }:
let
  flake = config.flake;
in
{
  flake.modules.nixos.donnager = { config, lib, ... }: {
    imports = with flake.modules.nixos; [ server-profile microvm-guest tailscale-microvm teleport-node teleport-enrollment ];

    networking.hostName = "donnager";
    deployment = {
      microvm.interfaceName = "lan0";
      tailscale = {
        interfaces = [ config.deployment.microvm.interfaceName ];
        metricsInterfaces = [ config.deployment.microvm.interfaceName ];
      };
      teleport-node.labels.type = "vm";
      alloy = {
        httpInterfaces = [ config.deployment.microvm.interfaceName ];
        lokiEndpoint = "http://thoth.jupiter.internal.cimbulka.net:3100/loki/api/v1/push";
      };
    };
    systemd.network = {
      networks.lan.domains = [ "~jupiter.internal.cimbulka.net" ];
      # The inherited --dns gate times out even when lookups succeed on the LAN.
      wait-online.extraArgs = lib.mkForce [ "--interface=${config.deployment.microvm.interfaceName}" "--ipv4" ];
    };

    microvm = {
      hypervisor = "qemu";
      cpu = "host";
      vcpu = 4;
      mem = 8192;
      interfaces = [{ type = "tap"; id = "vm-donnager"; mac = "02:00:00:00:00:04"; }];
      volumes = lib.optional config.services.tailscale.enable {
        image = "donnager-tailscale.img"; mountPoint = "/var/lib/tailscale"; size = 128;
      } ++ lib.optional config.services.teleport.enable {
        image = "donnager-teleport-node.img"; mountPoint = "/var/lib/teleport"; size = 512;
      };
    };
    boot.kernelModules = [ "kvm-intel" ];
    users.users.matyas.extraGroups = [ "kvm" ];
    system.stateVersion = "26.05";
  };
}
