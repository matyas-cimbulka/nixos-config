{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.matrix-vm = { config, lib, ... }:
    let
      hookshotAppEnabled = config.services.teleport.enable;
      hookshotOriginPort = 9900;
    in
    {
      imports = [ nixos.microvm-docker-profile nixos.element-web nixos.synapse nixos.hookshot nixos.mas ];

      networking.hostName = "matrix";

      deployment = {
        element-web.homeserverDomain = config.deployment.synapse.domain;

        synapse = {
          domain = "matrix.cimbulka.net";
          serverName = "cimbulka.net";
          dataDirectory = "/var/lib/matrix-synapse";
          databaseDirectory = "/var/lib/matrix-postgres-mas";
          mas = {
            endpoint = "http://mas:8080";
            secretFile = "/run/matrix-authentication/synapse-secret";
            secretService = "mas-state.service";
          };
        };

        hookshot = {
          serverName = config.deployment.synapse.serverName;
          operator = "@matyas:${config.deployment.synapse.serverName}";
          dataDirectory = "/var/lib/matrix-hookshot";
          webhookUrlPrefix = "http://127.0.0.1:9900/webhook/";
          webhookLoopbackPort = if hookshotAppEnabled then hookshotOriginPort else null;
        };

        mas = {
          domain = "mas.cimbulka.net";
          # Ingress has no fixed address on the bridge. MAS's default list ends at 10.63.255.255.
          trustedProxies = [ "10.77.0.0/24" ];
          serverName = config.deployment.synapse.serverName;
          dataDirectory = "/var/lib/matrix-authentication";
          providerId = "01M82BRDFNG4EK61TR5Y0W3NHQ";
          issuer = "https://id.cimbulka.net";
          clientId = "9ffb1fd9-45a4-4477-91a9-f9de91112023";
        };
      };
      virtualisation.oci-containers.containers = {
        element-web.ports = [ "8090:80" ];
        synapse.ports = [ "8008:8008" ];
        mas.ports = [ "8080:8080" ];
      };

      services.teleport.settings.app_service = lib.mkIf hookshotAppEnabled {
        enabled = true;
        apps = [{
          name = "hookshot-webhook";
          uri = "http://127.0.0.1:${toString hookshotOriginPort}";
          labels.access = "hookshot-webhook";
        }];
      };

      microvm = {
        vcpu = 4;
        mem = 6144;
        interfaces = [{ type = "tap"; id = "vm-matrix"; mac = "02:00:00:00:00:07"; }];
        volumes = [
          { image = "matrix-synapse.img"; mountPoint = config.deployment.synapse.dataDirectory; size = 10240; }
          { image = "matrix-postgres-mas.img"; mountPoint = config.deployment.synapse.databaseDirectory; size = 10240; }
          { image = "matrix-hookshot.img"; mountPoint = config.deployment.hookshot.dataDirectory; size = 256; }
          { image = "matrix-mas.img"; mountPoint = config.deployment.mas.dataDirectory; size = 2048; }
        ];
      };
    };
}
