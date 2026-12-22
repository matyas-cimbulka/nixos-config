{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos = {
    # Shared by every infrastructure VM. Docker VMs use microvm-docker-profile instead.
    microvm-profile = { config, lib, ... }:
      let
        lanInterface = config.deployment.microvm.interfaceName;
        name = config.networking.hostName;
      in
      {
        imports = [ nixos.server-profile nixos.microvm-guest nixos.teleport-node nixos.teleport-enrollment ];

        deployment = {
          microvm.interfaceName = "lan0";
          alloy.httpInterfaces = [ lanInterface ];
          teleport-node.labels.type = "vm";
        };
        microvm = {
          hypervisor = "qemu";
          volumes = lib.optional config.services.teleport.enable {
            image = "${name}-teleport-node.img";
            mountPoint = "/var/lib/teleport";
            size = 512;
          };
        };
        system.stateVersion = "26.05";
      };

    microvm-docker-profile = { config, ... }: {
      imports = [ nixos.microvm-profile nixos.docker nixos.docker-proxy ];

      deployment = {
        cadvisor.metricsInterface = config.deployment.microvm.interfaceName;
        docker-proxy = {
          # Outside Docker's default pools, so no other network can take the range first.
          subnet = "10.88.0.0/24";
          gateway = "10.88.0.1";
        };
      };
      # microvm.nix turns this off, but containers pull images and copy DNS settings at start.
      systemd.network.wait-online = {
        enable = true;
        extraArgs = [ "--ipv4" "--dns" ];
      };
      microvm.volumes = [{
        image = "${config.networking.hostName}-docker.img";
        mountPoint = "/var/lib/docker";
        size = 40960;
      }];
    };
  };
}
