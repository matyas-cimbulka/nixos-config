{ config, lib, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  # The way in from the tailnet and Cloudflare. It owns every route to the application VMs.
  flake.modules.nixos.ingress-vm = { config, ... }:
    let
      lanInterface = config.deployment.microvm.interfaceName;
      matrixHost = "Host(`matrix.cimbulka.net`)";
      vmHost = name: "${name}.jupiter.internal.cimbulka.net";
      vm = name: port: "http://${vmHost name}:${toString port}";
    in
    {
      imports = [ nixos.microvm-docker-profile nixos.tailscale-microvm nixos.cloudflare-tunnel nixos.traefik ];

      networking.hostName = "ingress";

      deployment = {
        cloudflare-tunnel.enable = true;
        tailscale = {
          interfaces = [ lanInterface ];
          metricsInterfaces = [ lanInterface ];
        };
        traefik = {
          portsByInterface = {
            ${lanInterface} = [ 80 443 8080 ];
            tailscale0 = [ 80 443 8080 ];
          };
          dnsServer = "10.77.0.1";
          acmeEmail = "matyas.cimbulka@gmail.com";
          acmeDirectory = "/var/lib/traefik-acme";

          dynamicConfig.http = {
            routers = lib.mapAttrs (name: router: { entryPoints = [ "websecure" ]; service = name; } // router) {
              pocket-id.rule = "Host(`id.cimbulka.net`)";
              teleport-control-plane.rule = "Host(`teleport.cimbulka.net`)";
              grafana.rule = "Host(`grafana.cimbulka.net`)";
              ai-gateway = {
                rule = "Host(`ai.cimbulka.net`)";
                observability = { accessLogs = false; tracing = false; }; # Keep OIDC callbacks out of ingress telemetry.
              };
              element-web.rule = "Host(`element.cimbulka.net`)";
              matrix-client-discovery = {
                rule = "Host(`cimbulka.net`) && Path(`/.well-known/matrix/client`)";
                service = "element-web";
                middlewares = [ "matrix-client-discovery" ];
              };
              synapse.rule = "${matrixHost} && (PathPrefix(`/_matrix/client/`) || PathPrefix(`/_matrix/media/`) || PathPrefix(`/_synapse/client/rendezvous/`))";
              mas.rule = "Host(`mas.cimbulka.net`)";
              # MAS answers the login calls of older clients in Synapse's place.
              mas-compat = {
                rule = "${matrixHost} && PathRegexp(`^/_matrix/client/(r0|v3|unstable)/(login|logout|logout/all|refresh)$`)";
                service = "mas";
                priority = 1000;
              };
            };
            services = lib.mapAttrs (_: url: { loadBalancer.servers = [{ inherit url; }]; }) {
              pocket-id = vm "identity" 1411;
              grafana = vm "monitoring" 3000;
              ai-gateway = vm "ai" 4000;
              element-web = vm "matrix" 8090;
              synapse = vm "matrix" 8008;
              mas = vm "matrix" 8080;
            } // {
              teleport-control-plane.loadBalancer = {
                servers = [{ url = "https://${vmHost "access"}:3080"; }];
                serversTransport = "teleport-control-plane";
              };
            };
            serversTransports.teleport-control-plane = {
              serverName = "teleport.cimbulka.net";
              rootCAs = [ "/etc/traefik/teleport-origin.pem" ];
              disableHTTP2 = true;
            };
            middlewares.matrix-client-discovery.headers.customResponseHeaders = {
              Content-Type = "application/json";
              Access-Control-Allow-Origin = "*";
            };
          };
        };
      };

      microvm = {
        vcpu = 2;
        mem = 1024;
        interfaces = [{ type = "tap"; id = "vm-ingress"; mac = "02:00:00:00:00:02"; }];
        volumes = [
          { image = "ingress-tailscale.img"; mountPoint = "/var/lib/tailscale"; size = 128; }
          { image = "ingress-traefik-acme.img"; mountPoint = config.deployment.traefik.acmeDirectory; size = 128; }
        ];
      };
    };
}
