{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  # Teleport's control plane.
  flake.modules.nixos.access-vm = { config, ... }: {
    imports = [ nixos.microvm-docker-profile nixos.teleport-control-plane ];

    networking.hostName = "access";

    deployment.teleport-control-plane = {
      domain = "teleport.cimbulka.net";
      dataVolume = "/var/lib/teleport-control-plane";
    };
    virtualisation.oci-containers.containers.teleport-control-plane.ports = [ "3080:3080" ];

    microvm = {
      vcpu = 2;
      mem = 2560;
      interfaces = [{ type = "tap"; id = "vm-access"; mac = "02:00:00:00:00:06"; }];
      volumes = [{
        image = "access-teleport-control-plane.img";
        mountPoint = config.deployment.teleport-control-plane.dataVolume;
        size = 10240;
      }];
    };
  };
}
