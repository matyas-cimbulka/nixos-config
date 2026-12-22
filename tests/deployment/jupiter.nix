{ config, deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check sameMembers bridgeName bridgeAddress internalDomain;
  jupiter = config.flake.nixosConfigurations.jupiter;
  guests = host.microvm.vms;
  names = builtins.attrNames guests;
  dockerVms = builtins.filter (machine: machine.virtualisation.docker.enable) (map guest names);
  taps = lib.concatMap (name: lib.filter (interface: interface.type == "tap") (guest name).microvm.interfaces) names;
  wanName = host.systemd.network.links."10-wan".linkConfig.Name;
in
{
  flake.lib.deploymentTests = {
    jupiter = {
      evaluates = builtins.deepSeq jupiter.config.system.build.toplevel.drvPath true;
      standalone-home-evaluates = builtins.deepSeq config.flake.homeConfigurations.matyas-server.activationPackage.drvPath true;
      docker-vms-wait-for-the-network = check "Docker VMs must have an address and DNS before their containers pull images."
        (lib.all (machine: machine.systemd.network.wait-online.enable
          && lib.all (flag: builtins.elem flag machine.systemd.network.wait-online.extraArgs) [ "--ipv4" "--dns" ]) dockerVms);
      proxy-network-avoids-docker-defaults = check "The fixed proxy range must be outside the pools Docker picks from, or another network can take it first."
        (lib.all (machine: !(lib.any (pool: lib.hasPrefix pool machine.deployment.docker-proxy.subnet) [ "172." "192.168." ])) dockerVms);
      expected-guests-are-registered = check "Jupiter must register exactly the seven role-named VMs."
        (sameMembers names [ "access" "ai" "dns" "identity" "ingress" "matrix" "monitoring" ]);
      guest-identities-match-registration = check "Guest hostnames and TAP identities must agree with Jupiter's VM registration."
        (lib.all (name: (guest name).networking.hostName == name
          && lib.any (interface: interface.type == "tap" && interface.id == "vm-${name}") (guest name).microvm.interfaces) names);
      taps-attach-to-configured-bridge = check "Every guest TAP must match the host bridge attachment rule."
        (host.systemd.network.netdevs.microvm-br.netdevConfig.Kind == "bridge"
          && builtins.elem "vm-*" (lib.toList host.systemd.network.networks.microvm-tap.matchConfig.Name)
          && lib.toList host.systemd.network.networks.microvm-tap.networkConfig.Bridge == [ bridgeName ]
          && lib.all (interface: lib.hasPrefix "vm-" interface.id) taps);
      tap-addresses-are-unique = check "Guest TAP interfaces must have unique MAC addresses."
        (builtins.length taps == builtins.length (lib.unique (map (interface: interface.mac) taps)));
      bridge-dns-and-router-match-network = check "Guest DHCP must advertise the actual bridge as router and DNS server."
        (host.services.dnsmasq.enable
          && builtins.elem bridgeName host.services.dnsmasq.settings.interface
          && builtins.elem "option:router,${bridgeAddress}" host.services.dnsmasq.settings.dhcp-option
          && builtins.elem "option:dns-server,${bridgeAddress}" host.services.dnsmasq.settings.dhcp-option);
      nat-follows-interface-names = check "Guest NAT must use the declared WAN link and MicroVM bridge."
        (host.networking.nat.enable && host.networking.nat.externalInterface == wanName
          && builtins.elem bridgeName host.networking.nat.internalInterfaces);
      guest-domain-routing-follows-host-dns = check "Every guest must route the host's internal DNS domain through its LAN network."
        (lib.all (name: builtins.elem "~${internalDomain}"
          (guest name).systemd.network.networks.lan.domains) names);
      vm-startup-orders-after-prerequisites = check "VMs must start after internal DNS and secrets, but a restart of either must not restart them."
        (lib.all (service: lib.all (unit: builtins.elem service host.systemd.services.${unit}.after
            && builtins.elem service host.systemd.services.${unit}.wants
            && !(builtins.elem service host.systemd.services.${unit}.requires))
          (if service == "dnsmasq.service" then [ "microvm@" ] else map (name: "microvm@${name}") names))
          [ "dnsmasq.service" "sops-install-secrets.service" ]);
      only-connectivity-vms-join-tailscale = check "Only Jupiter, DNS and ingress may join Tailscale, so app ports are reachable only through the VM network."
        (host.services.tailscale.enable
          && builtins.filter (name: (guest name).services.tailscale.enable) names == [ "dns" "ingress" ]);
      app-change-leaves-other-vms-alone = check "Updating one application VM must not change any other VM's system."
        (let
          changed = deploymentHelpers.extendHost { microvm.vms.ai.config = {
            virtualisation.oci-containers.containers.litellm.image = lib.mkForce "example.invalid/litellm:next";
            microvm.mem = lib.mkForce 3072;
          }; };
          systemOf = machine: machine.system.build.toplevel.drvPath;
        in systemOf (changed.guest "ai") != systemOf (guest "ai")
          && lib.all (name: systemOf (changed.guest name) == systemOf (guest name)) (lib.remove "ai" names));
      credential-names-fit = check "QEMU fw_cfg credential names must fit the 55-byte limit."
        (lib.all (name: lib.all (credential: builtins.stringLength "opt/io.systemd.credentials/${credential}" <= 55)
          (builtins.attrNames (guest name).microvm.credentialFiles)) names);
      host-tailscale-uses-deployment-secret = check "Jupiter's own Tailscale enrollment must use its SOPS secret and wait for secret preparation."
        (host.services.tailscale.authKeyFile == host.sops.secrets.tailscale-server-oauth.path
          && builtins.elem "sops-install-secrets.service" host.systemd.services.tailscaled-autoconnect.requires
          && builtins.elem "sops-install-secrets.service" host.systemd.services.tailscaled-autoconnect.after);
      guest-debugging-homes-stay-ephemeral = check "The deployed guests must retain Matyas tools without home-directory persistence or host-home sharing."
        (lib.all (name: let machine = guest name; in
          machine.users.users.matyas.isNormalUser
          && machine.home-manager.users.matyas.programs.btop.enable
          && lib.all (volume: !(lib.hasPrefix "/home" volume.mountPoint)) machine.microvm.volumes
          && lib.all (share: !(lib.hasPrefix "/home" share.source)) machine.microvm.shares) names);
    };
    guests = lib.mapAttrs (_: vm:
      builtins.deepSeq vm.config.config.system.build.toplevel.drvPath true
    ) guests;
  };
}
