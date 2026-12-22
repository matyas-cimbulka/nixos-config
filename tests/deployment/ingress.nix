{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring sameMembers tcpPorts internalHost commandValue tracesReachTempo;
  ingress = guest "ingress";
  access = guest "access";
  ai = guest "ai";
  identity = guest "identity";
  matrix = guest "matrix";
  monitoring = guest "monitoring";
  containers = ingress.virtualisation.oci-containers.containers;
  lan = ingress.deployment.microvm.interfaceName;
  http = ingress.deployment.traefik.dynamicConfig.http;
  # Follows a published container port from the ingress URL to the VM that serves it.
  servedBy = service: scheme: vm: container: containerPort:
    let port = lib.head (lib.splitString ":" (lib.findFirst (lib.hasSuffix ":${toString containerPort}")
      (throw "${container} does not publish ${toString containerPort}.") vm.virtualisation.oci-containers.containers.${container}.ports));
    in http.services.${service}.loadBalancer.servers == [{ url = "${scheme}://${internalHost vm}:${port}"; }];
in
{
  flake.lib.deploymentTests.ingress = {
    traefik-credential-wiring = credentialWiring {
      vm = "ingress"; service = containers.traefik.serviceName; name = "cloudflare-dns.env";
      source = host.sops.templates."cloudflare-dns.env".path;
      consumedPaths = containers.traefik.environmentFiles;
    };
    tailscale-credential-wiring = credentialWiring {
      vm = "ingress"; service = "tailscaled-autoconnect"; name = "tailscale-vm-oauth";
      source = host.sops.secrets.tailscale-vm-oauth.path;
      consumedPaths = [ ingress.services.tailscale.authKeyFile ];
    };
    cloudflare-token-template-uses-its-secret = check "Traefik's environment template must reference the Cloudflare DNS token."
      (lib.hasInfix "CF_DNS_API_TOKEN=${host.sops.placeholder.cloudflare-dns-api-token}" host.sops.templates."cloudflare-dns.env".content
        && host.sops.templates."cloudflare-dns.env".mode == "0400");
    cloudflare-tunnel-runs-on-ingress = check "Only the ingress VM may run the dashboard-managed Cloudflare Tunnel, with its systemd token file."
      (let service = ingress.systemd.services.cloudflared-tunnel or {}; in
        builtins.elem "multi-user.target" (service.wantedBy or [])
        && lib.hasSuffix " tunnel --no-autoupdate run --token-file /run/credentials/cloudflared-tunnel.service/cloudflare-tunnel-token"
          (service.serviceConfig.ExecStart or "")
        && lib.all (machine: !(machine.systemd.services ? cloudflared-tunnel))
          ([ host ] ++ map guest (lib.remove "ingress" (builtins.attrNames host.microvm.vms))));
    cloudflare-tunnel-credential-wiring = credentialWiring {
      vm = "ingress"; service = "cloudflared-tunnel"; name = "cloudflare-tunnel-token";
      source = host.sops.secrets.cloudflare-tunnel-token.path;
      consumedPaths = [ ingress.deployment.cloudflare-tunnel.tokenFile ];
    };
    traefik-exposure-is-explicit = check "Ingress must explicitly permit 80/443/8080 on LAN and Tailscale for the current debugging policy."
      (sameMembers (builtins.attrNames ingress.deployment.traefik.portsByInterface) [ lan "tailscale0" ]
        && sameMembers ingress.deployment.traefik.portsByInterface.${lan} [ 80 443 8080 ]
        && sameMembers ingress.deployment.traefik.portsByInterface.tailscale0 [ 80 443 8080 ]
        && lib.all (port: builtins.elem port (tcpPorts ingress lan) && builtins.elem port (tcpPorts ingress "tailscale0")) [ 80 443 8080 ]);
    traefik-publication-matches-exposure = check "Traefik must publish exactly the deployment-approved host ports."
      (sameMembers containers.traefik.ports [ "80:80" "443:443" "8080:8080" ]
        && ingress.networking.nftables.tables ? traefik-exposure
        && lib.hasInfix "priority -110" ingress.networking.nftables.tables.traefik-exposure.content);
    traefik-has-no-docker-access = check "Traefik must take every route from its file configuration, without the Docker socket."
      (!(lib.any (lib.hasInfix "docker.sock") containers.traefik.volumes)
        && !(lib.any (lib.hasPrefix "--providers.docker") containers.traefik.cmd));
    routes-follow-app-vms = check "Each site must route to the VM and published port that serves it."
      (servedBy "pocket-id" "http" identity "pocket-id" 1411
        && servedBy "teleport-control-plane" "https" access "teleport-control-plane" 3080
        && servedBy "synapse" "http" matrix "synapse" 8008
        && servedBy "mas" "http" matrix "mas" 8080
        && servedBy "element-web" "http" matrix "element-web" 80
        && servedBy "ai-gateway" "http" ai "litellm" 4000
        && http.services.grafana.loadBalancer.servers == [{
          url = "http://${internalHost monitoring}:${toString monitoring.services.grafana.settings.server.http_port}";
        }]);
    routes-match-public-domains = check "Every router must use HTTPS and the domain its application is configured with."
      (let
        inherit (http) routers;
        matrixHost = "Host(`${matrix.deployment.synapse.domain}`)";
      in lib.all (router: router.entryPoints == [ "websecure" ] && http.services ? ${router.service}) (builtins.attrValues routers)
        && lib.mapAttrs (_: router: router.rule) routers == {
          pocket-id = "Host(`${identity.deployment.pocket-id.domain}`)";
          teleport-control-plane = "Host(`${access.deployment.teleport-control-plane.domain}`)";
          grafana = "Host(`${monitoring.deployment.grafana.domain}`)";
          ai-gateway = "Host(`${ai.deployment.ai-gateway.host}`)";
          element-web = "Host(`element.cimbulka.net`)";
          matrix-client-discovery = "Host(`${matrix.deployment.synapse.serverName}`) && Path(`/.well-known/matrix/client`)";
          synapse = "${matrixHost} && (PathPrefix(`/_matrix/client/`) || PathPrefix(`/_matrix/media/`) || PathPrefix(`/_synapse/client/rendezvous/`))";
          mas = "Host(`${matrix.deployment.mas.domain}`)";
          mas-compat = "${matrixHost} && PathRegexp(`^/_matrix/client/(r0|v3|unstable)/(login|logout|logout/all|refresh)$`)";
        });
    matrix-routes-keep-their-options = check "MAS must win legacy login routes, and discovery must answer browsers as JSON."
      (http.routers.mas-compat.service == "mas" && http.routers.mas-compat.priority == 1000
        && http.routers.matrix-client-discovery.service == "element-web"
        && http.routers.matrix-client-discovery.middlewares == [ "matrix-client-discovery" ]
        && http.middlewares.matrix-client-discovery.headers.customResponseHeaders == {
          Content-Type = "application/json"; Access-Control-Allow-Origin = "*";
        });
    ai-gateway-callbacks-stay-out-of-telemetry = check "The AI gateway route must not log or trace its OIDC callbacks."
      (http.routers.ai-gateway.observability == { accessLogs = false; tracing = false; });
    teleport-origin-tls-is-verified = check "Traefik must trust only Teleport's origin certificate, and must not receive its private key."
      (let transport = http.serversTransports.teleport-control-plane; in
        http.services.teleport-control-plane.loadBalancer.serversTransport == "teleport-control-plane"
        && transport.serverName == access.deployment.teleport-control-plane.domain && !(transport.insecureSkipVerify or false)
        && transport.rootCAs == [ "/etc/traefik/teleport-origin.pem" ] && transport.disableHTTP2
        && builtins.elem "/run/teleport-origin/cert.pem:/etc/traefik/teleport-origin.pem:ro" containers.traefik.volumes
        && !(ingress.microvm.credentialFiles ? "teleport-origin-key.pem"));
    teleport-origin-certificate-wiring = credentialWiring {
      vm = "ingress"; service = containers.traefik.serviceName; name = "teleport-origin-cert.pem";
      source = "/var/lib/teleport-origin-tls/cert.pem";
      consumedPaths = lib.splitString " " ingress.systemd.services.${containers.traefik.serviceName}.preStart;
    };
    certificates-have-their-own-volume = check "Traefik's certificates must persist outside Docker's image store."
      (builtins.elem "/var/lib/traefik-acme:/letsencrypt" containers.traefik.volumes
        && lib.any (volume: volume.mountPoint == "/var/lib/traefik-acme") ingress.microvm.volumes);
    traces-reach-tempo = tracesReachTempo ingress
      (commandValue "--tracing.otlp.http.endpoint=" containers.traefik.cmd);
    dns-server-follows-host-bridge = check "Traefik container DNS must use Jupiter's bridge DNS service."
      (ingress.deployment.traefik.dnsServer == deploymentHelpers.bridgeAddress
        && builtins.elem "--dns=${deploymentHelpers.bridgeAddress}" containers.traefik.extraOptions);
    wait-online-checks-dns = check "Ingress must wait for working DNS before it joins Tailscale."
      (builtins.elem "--dns" ingress.systemd.network.wait-online.extraArgs);
  };
}
