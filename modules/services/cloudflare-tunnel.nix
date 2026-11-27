{
  flake.modules.nixos.cloudflare-tunnel = { config, lib, pkgs, ... }:
    let
      cfg = config.deployment.cloudflare-tunnel;
    in
    {
      options.deployment.cloudflare-tunnel = {
        enable = lib.mkEnableOption "a remotely managed Cloudflare Tunnel connector";
        tokenFile = lib.mkOption {
          type = lib.types.strMatching "/run/.*";
          description = "Runtime path to the dashboard-managed tunnel token. The deployment supplies the credential and its startup wiring.";
        };
      };

      config = lib.mkIf cfg.enable {
        systemd.services.cloudflared-tunnel = {
          description = "Cloudflare Tunnel connector";
          wantedBy = [ "multi-user.target" ];
          wants = [ "network-online.target" ];
          after = [ "network-online.target" ];
          serviceConfig = {
            ExecStart = "${lib.getExe pkgs.cloudflared} tunnel --no-autoupdate run --token-file ${lib.escapeShellArg cfg.tokenFile}";
            DynamicUser = true;
            Restart = "on-failure";
            RestartSec = "5s";
          };
        };
      };
    };
}
