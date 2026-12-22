{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  # Sign-in for every other service. Apart from access, so its updates don't cut Teleport sessions.
  flake.modules.nixos.identity-vm = { config, ... }: {
    imports = [ nixos.microvm-docker-profile nixos.pocket-id ];

    networking.hostName = "identity";

    deployment.pocket-id = {
      domain = "id.cimbulka.net";
      metricsInterfaces = [ config.deployment.microvm.interfaceName ];
      # Ingress has no fixed address on the bridge, so trust the VM network.
      trustedProxies = [ "10.77.0.0/24" ];
      dataVolume = "/var/lib/pocket-id";
      smtp = {
        host = "smtp.purelymail.com";
        port = 587;
        from = "id@cimbulka.net";
        user = "id@cimbulka.net";
        tls = "starttls";
      };
    };
    virtualisation.oci-containers.containers.pocket-id.ports = [ "1411:1411" ];

    microvm = {
      vcpu = 1;
      mem = 1024;
      interfaces = [{ type = "tap"; id = "vm-identity"; mac = "02:00:00:00:00:05"; }];
      volumes = [{ image = "identity-pocket-id.img"; mountPoint = config.deployment.pocket-id.dataVolume; size = 1024; }];
    };
  };
}
