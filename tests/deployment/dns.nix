{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring tcpPorts udpPorts internalHost internalDomain;
  dns = guest "dns";
  behemoth = guest "behemoth";
  blocky = dns.deployment.tailscale-dns;
  lan = dns.deployment.microvm.interfaceName;
in
{
  flake.lib.deploymentTests.dns = {
    cloudflare-tunnel-runs-on-dns = check "The DNS VM alone must run the dashboard-managed Cloudflare Tunnel with its systemd token file."
      (let
        service = dns.systemd.services.cloudflared-tunnel or {};
      in builtins.elem "multi-user.target" (service.wantedBy or [])
        && lib.hasSuffix " tunnel --no-autoupdate run --token-file /run/credentials/cloudflared-tunnel.service/cloudflare-tunnel-token"
          (service.serviceConfig.ExecStart or "")
        && !(host.systemd.services ? cloudflared-tunnel)
        && !(behemoth.systemd.services ? cloudflared-tunnel)
        && !((guest "monitoring").systemd.services ? cloudflared-tunnel));
    cloudflare-tunnel-credential-wiring = credentialWiring {
      vm = "dns"; service = "cloudflared-tunnel"; name = "cloudflare-tunnel-token";
      source = host.sops.secrets.cloudflare-tunnel-token.path;
      consumedPaths = [ dns.deployment.cloudflare-tunnel.tokenFile ];
    };
    wait-online-does-not-block-on-split-dns = check "The DNS VM must wait for IPv4 without requiring DNS readiness; Behemoth must retain the DNS check."
      (let
        waitOnline = dns.systemd.network.wait-online;
      in waitOnline.enable
        && builtins.elem "--ipv4" waitOnline.extraArgs
        && !(builtins.elem "--dns" waitOnline.extraArgs)
        && builtins.elem "--dns" behemoth.systemd.network.wait-online.extraArgs);
    tailscale-credential-wiring = credentialWiring {
      vm = "dns"; service = "tailscaled-autoconnect"; name = "tailscale-vm-oauth";
      source = host.sops.secrets.tailscale-vm-oauth.path;
      consumedPaths = [ dns.services.tailscale.authKeyFile ];
    };
    dns-is-exposed-only-to-tailnet = check "Blocky must be selected on Tailscale, with TCP/UDP DNS closed on the guest LAN."
      (blocky.dnsInterfaces == [ "tailscale0" ]
        && builtins.elem blocky.dnsPort (tcpPorts dns "tailscale0")
        && builtins.elem blocky.dnsPort (udpPorts dns "tailscale0")
        && !(builtins.elem blocky.dnsPort (tcpPorts dns lan))
        && !(builtins.elem blocky.dnsPort (udpPorts dns lan))
        && !(builtins.elem blocky.dnsPort dns.networking.firewall.allowedTCPPorts)
        && !(builtins.elem blocky.dnsPort dns.networking.firewall.allowedUDPPorts));
    blocky-metrics-are-internal = check "Blocky metrics must stay on the internal guest interface."
      (blocky.metricsInterfaces == [ lan ] && dns.services.blocky.settings.prometheus.enable
        && lib.all (port: builtins.elem port (tcpPorts dns lan)
          && !(builtins.elem port (tcpPorts dns "tailscale0"))) [ blocky.metricsHttpPort blocky.metricsHttpsPort ]);
    public-zone-uses-ingress-tailnet-address = check "Public service DNS must retain the explicitly assigned Behemoth tailnet address, not an internal bridge address."
      (blocky.mappings."cimbulka.net" == "100.119.128.83");
    internal-zone-is-excluded-from-public-wildcard = check "The internal zone must remain distinct from the public wildcard mapping."
      (dns.services.blocky.settings.customDNS.filterUnmappedTypes
        && lib.hasPrefix "internal.cimbulka.net." blocky.zone && lib.hasSuffix ".internal.cimbulka.net" internalDomain
        && lib.hasInfix "TXT" blocky.zone);
    host-public-dns-aliases-follow-ingress = check "Jupiter's internal DNS aliases must route ID and Grafana hostnames to Behemoth."
      (builtins.elem "${behemoth.deployment.pocket-id.domain},${internalHost behemoth}" host.services.dnsmasq.settings.cname
        && builtins.elem "${(guest "monitoring").deployment.grafana.domain},${internalHost behemoth}" host.services.dnsmasq.settings.cname);
    teleport-dns-follows-internal-ingress = check "The DNS VM must route the Teleport hostname to Jupiter's internal DNS without changing the LAN's default DNS route."
      (let
        lanNetwork = dns.systemd.network.networks.lan;
        domain = behemoth.deployment.teleport-control-plane.domain;
      in builtins.elem "~${domain}" lanNetwork.domains
        && builtins.elem "~${internalDomain}" lanNetwork.domains
        && !(lanNetwork.networkConfig.DNSDefaultRoute or false)
        && builtins.elem "${domain},${internalHost behemoth}" host.services.dnsmasq.settings.cname);
    guest-resolver-keeps-host-dns = check "The DNS VM must retain host DNS resolution without Tailscale overwriting it or the stub occupying port 53."
      (!dns.services.resolved.settings.Resolve.DNSStubListener
        && builtins.elem "--accept-dns=false" dns.services.tailscale.extraSetFlags
        && dns.environment.etc."resolv.conf".source == "/run/systemd/resolve/resolv.conf");
  };
}
