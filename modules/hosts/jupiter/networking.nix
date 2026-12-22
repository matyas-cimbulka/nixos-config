{
  flake.modules.nixos.jupiter-network = {
    systemd.network = {
      links."10-wan" = {
        matchConfig.PermanentMACAddress = "90:1b:0e:fc:ee:3d";

        linkConfig = {
          NamePolicy = "";
          Name = "wan0";
        };
      };

      networks.wan = {
        matchConfig.PermanentMACAddress = "90:1b:0e:fc:ee:3d";

        address = [
          "188.40.66.246/32"
        ];

        routes = [
          {
            Gateway = "188.40.66.193";
            GatewayOnLink = true;
          }
        ];

        DHCP = "no";
      };
    };
  };
}
