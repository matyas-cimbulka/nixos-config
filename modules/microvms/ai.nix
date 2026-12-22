{ config, ... }:
let
  inherit (config.flake.modules) nixos;
in
{
  flake.modules.nixos.ai-vm = { config, lib, ... }: {
    imports = [ nixos.microvm-docker-profile nixos.ai-gateway ];

    networking.hostName = "ai";

    deployment.ai-gateway = {
      enable = true;
      host = "ai.cimbulka.net";
      stateDirectory = "/var/lib/ai-gateway";
      oidc = {
        issuer = "https://id.cimbulka.net";
        clientId = "be072be0-88db-48b2-862d-f2572d0768d8";
        adminSubject = "dda157c1-bf90-4c98-842c-f3bc3578f032";
      };
    };
    virtualisation.oci-containers.containers = lib.mkIf config.deployment.ai-gateway.enable {
      litellm.ports = [ "4000:4000" ];
    };

    # Teleport users off the tailnet reach LiteLLM through this VM's own agent.
    services.teleport.settings.app_service = lib.mkIf (config.services.teleport.enable && config.deployment.ai-gateway.enable) {
      enabled = true;
      apps = [{ name = "ai-gateway"; uri = "http://127.0.0.1:4000"; labels.access = "ai-gateway"; }];
    };

    microvm = {
      vcpu = 2;
      mem = 4096;
      interfaces = [{ type = "tap"; id = "vm-ai"; mac = "02:00:00:00:00:08"; }];
      volumes = lib.optional config.deployment.ai-gateway.enable {
        image = "ai-gateway.img";
        mountPoint = config.deployment.ai-gateway.stateDirectory;
        size = 10240;
      };
    };
  };
}
