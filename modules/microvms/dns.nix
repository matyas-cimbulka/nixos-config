{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  # DNS for tailnet devices. Apart from ingress, so route changes don't interrupt it.
  flake.modules.nixos.dns-vm = { config, lib, ... }:
    let
      lanInterface = config.deployment.microvm.interfaceName;
    in
    {
      imports = [ nixos.microvm-profile nixos.tailscale-microvm nixos.tailscale-dns ];

      networking.hostName = "dns";

      deployment = {
        tailscale = {
          interfaces = [ lanInterface ];
          metricsInterfaces = [ lanInterface ];
        };
        tailscale-dns = {
          dnsInterfaces = [ "tailscale0" ];
          metricsInterfaces = [ lanInterface ];
          upstreams = [ "1.1.1.1" "1.0.0.1" ];
          mappings."cimbulka.net" = "100.119.128.83";
          zone = ''
            internal.cimbulka.net. 300 IN TXT "bridge-only"
          '';
        };
      };

      # The inherited --dns check times out with this VM's split DNS.
      systemd.network.wait-online.extraArgs = lib.mkForce [ "--ipv4" ];

      microvm = {
        vcpu = 1;
        mem = 512;
        interfaces = [{ type = "tap"; id = "vm-dns"; mac = "02:00:00:00:00:01"; }];
        volumes = [{ image = "dns-tailscale.img"; mountPoint = "/var/lib/tailscale"; size = 128; }];
      };
    };
}
