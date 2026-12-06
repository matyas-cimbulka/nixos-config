{
  flake.modules.nixos.ai-gateway = { config, lib, options, pkgs, ... }:
    let
      cfg = config.deployment.ai-gateway;
      inherit (lib) mkIf mkOption types;
      str = description: mkOption { type = types.nonEmptyStr; inherit description; };
      container = config.virtualisation.oci-containers.containers;
      image = {
        lite = "ghcr.io/berriai/litellm:v1.111.1@sha256:83ead050a8e93842f3468a6cad3c43a0abb267915cdc84a0db8354cfd42dfd7c";
        bridge = "docker.io/eceasy/cli-proxy-api:v8.1.8@sha256:29717a242f16aa12256b36a2d86f5ac7bbfe2dd002f23ce66eeb27fddbc096c0";
        db = "docker.io/library/postgres:17.9-bookworm@sha256:47f917f7409eacd22fc5dfb1dee634e1b55cf0c01d1a7eb701be2227a03e0641";
      };
      stateMount = name: "${cfg.stateDirectory}/${name}";
      runtime = "/run/ai-gateway";
      liteConfig = builtins.toFile "litellm.json" (builtins.toJSON {
        # Each prefix reaches exactly one subscription; check_provider_endpoint lists real IDs.
        model_list = [{
          model_name = "claude-*";
          litellm_params = { model = "anthropic/claude-*"; api_base = "http://claude-bridge:8317"; api_key = "os.environ/CLAUDE_BRIDGE_KEY"; };
        }] ++ map (prefix: {
          model_name = "${prefix}-*";
          litellm_params.model = "chatgpt/${prefix}-*";
          model_info.mode = "responses";
        }) [ "gpt" "codex" ];
        general_settings = {
          master_key = "os.environ/LITELLM_MASTER_KEY";
          database_url = "os.environ/DATABASE_URL";
          ui_access_mode = "admin_only";
          disable_env_credential_login = true;
          store_model_in_db = false;
          disable_password_login_when_sso_enabled = true;
        };
        litellm_settings = {
          callbacks = [ "prometheus" ];
          check_provider_endpoint = true;
          require_auth_for_metrics_endpoint = true;
          prometheus_exclude_labels = [ "end_user" "user" "user_email" "client_ip" "user_agent" "hashed_api_key" ];
          turn_off_message_logging = true;
          key_generation_settings.personal_key_generation.allowed_user_roles = [ "proxy_admin" ];
        };
      });
      bridgeConfig = pkgs.writeText "claude-bridge-public.json" (builtins.toJSON {
        # Commercial mode disables error-only request capture as well as full request logs.
        server = { host = "0.0.0.0"; port = 8317; commercial-mode = true; };
        management = { allow-remote = false; secret-key = ""; disable-control-panel = true; };
        oauth.auth-dir = "/auth";
        observability.logs = { debug = false; request-log = false; };
      });
      attach = [ "ai-gateway-networks.service" "ai-gateway-prepare.service" ];
    in
    {
      options.deployment.ai-gateway = {
        enable = lib.mkEnableOption "the subscription-only LiteLLM and Claude gateway";
        host = mkOption {
          type = types.strMatching "[a-zA-Z0-9.-]+";
          description = "HTTPS hostname used by both the dashboard and inference.";
        };
        stateDirectory = mkOption {
          type = types.strMatching "/var/lib/[a-zA-Z0-9_-]+";
          description = "Dedicated persistent mount for PostgreSQL and subscription OAuth state.";
        };
        oidc = {
          issuer = mkOption {
            type = types.strMatching "https://[a-zA-Z0-9.-]+";
            description = "Pocket ID HTTPS origin for administrative sign-in.";
          };
          clientId = str "Pocket ID OIDC client ID.";
          adminSubject = str "Stable OIDC subject of the sole proxy administrator.";
          clientSecretCredential = str "Name of the systemd credential holding the Pocket ID client secret.";
        };
      };

      config = mkIf cfg.enable (lib.mkMerge [ {
        assertions = [
          {
            assertion = config.virtualisation.docker.enable && config.virtualisation.oci-containers.backend == "docker";
            message = "The AI gateway requires the Docker OCI backend.";
          }
          {
            assertion = container ? traefik;
            message = "The AI gateway requires a local Traefik container for private HTTPS.";
          }
        ];

        # LiteLLM authenticates the dashboard (Pocket ID admin) and inference (virtual keys).
        deployment.traefik.dynamicConfig.http = {
          routers.ai-gateway = {
            rule = "Host(`${cfg.host}`)";
            entryPoints = [ "websecure" ];
            service = "ai-gateway";
            observability = { accessLogs = false; tracing = false; }; # Keep OIDC callbacks out of ingress telemetry.
          };
          services.ai-gateway.loadBalancer.servers = [{ url = "http://litellm:4000"; }];
        };

        virtualisation.oci-containers.containers = {
          litellm = {
            image = image.lite;
            networks = [ "proxy" "litellm-db" "claude-bridge" ];
            dependsOn = [ "litellm-postgres" ];
            volumes = [ "${liteConfig}:/etc/litellm.json:ro" "${stateMount "chatgpt"}:/oauth:rw" ];
            environmentFiles = [ "${runtime}/litellm.env" ];
            environment = {
              CHATGPT_TOKEN_DIR = "/oauth";
              LITELLM_DISABLE_ACCESS_LOG_PATHS = "/sso/callback";
              PROXY_BASE_URL = "https://${cfg.host}";
              PROXY_ADMIN_ID = cfg.oidc.adminSubject;
              GENERIC_CLIENT_ID = cfg.oidc.clientId;
              GENERIC_AUTHORIZATION_ENDPOINT = "${cfg.oidc.issuer}/authorize";
              GENERIC_TOKEN_ENDPOINT = "${cfg.oidc.issuer}/api/oidc/token";
              GENERIC_USERINFO_ENDPOINT = "${cfg.oidc.issuer}/api/oidc/userinfo";
              GENERIC_USER_ID_ATTRIBUTE = "sub";
              GENERIC_CLIENT_USE_PKCE = "true";
              GENERIC_SCOPE = "openid profile email";
              AUTO_REDIRECT_UI_LOGIN_TO_SSO = "true";
              DOCS_URL = "/docs";
              ROOT_REDIRECT_URL = "/ui";
            };
            cmd = [ "--config" "/etc/litellm.json" "--port" "4000" ];
          };
          litellm-postgres = {
            image = image.db;
            networks = [ "litellm-db" ];
            volumes = [ "${stateMount "postgres"}:/var/lib/postgresql/data" "${runtime}/database-password:${runtime}/database-password:ro" ];
            environment = { POSTGRES_USER = "litellm"; POSTGRES_DB = "litellm"; POSTGRES_PASSWORD_FILE = "${runtime}/database-password"; };
          };
          claude-bridge = {
            image = image.bridge;
            networks = [ "claude-bridge" ];
            volumes = [ "${runtime}/claude-bridge.json:/bridge.json:ro" "${stateMount "claude"}:/auth:rw" ];
            cmd = [ "./CLIProxyAPI" "-config" "/bridge.json" ];
          };
        };

        systemd.services = {
          ai-gateway-networks = {
            description = "Create AI gateway Docker networks";
            requires = [ "docker.service" ];
            after = [ "docker.service" ];
            partOf = [ "docker.service" ];
            serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
            path = [ config.virtualisation.docker.package ];
            script = ''
              docker network inspect litellm-db >/dev/null 2>&1 || docker network create --internal litellm-db
              # The bridge needs internet egress for Claude, so its network cannot be internal.
              docker network inspect claude-bridge >/dev/null 2>&1 || docker network create claude-bridge
              test "$(docker network inspect -f '{{.Internal}}' litellm-db)" = true
            '';
          };
          # Internal secrets live beside the database they belong to, as MAS's do.
          ai-gateway-prepare = {
            description = "Prepare private AI gateway storage and secrets";
            unitConfig.RequiresMountsFor = cfg.stateDirectory;
            serviceConfig = {
              Type = "oneshot";
              RemainAfterExit = true;
              RuntimeDirectory = "ai-gateway";
              RuntimeDirectoryMode = "0700";
              UMask = "0077";
              ImportCredential = [ cfg.oidc.clientSecretCredential ];
            };
            path = [ pkgs.openssl pkgs.jq ];
            script = ''
              state=${lib.escapeShellArg cfg.stateDirectory}
              chmod 0700 "$state"
              install -d -m 0700 "$state/claude" "$state/secrets"
              install -d -m 0700 -o 65532 -g 65532 "$state/chatgpt"
              install -d -m 0700 -o 999 -g 999 "$state/postgres"
              for key in database-password bridge-key salt-key master-key; do
                file="$state/secrets/$key"
                if [ ! -s "$file" ]; then
                  temp=$(mktemp "$file.XXXXXXXX")
                  if [ "$key" = master-key ]; then printf 'sk-' > "$temp"; fi
                  openssl rand -hex 32 >> "$temp"
                  mv "$temp" "$file"
                fi
              done
              install -m 0400 -o 999 -g 999 "$state/secrets/database-password" ${runtime}/database-password
              printf '%s\n' \
                "LITELLM_MASTER_KEY=$(<"$state/secrets/master-key")" \
                "LITELLM_SALT_KEY=$(<"$state/secrets/salt-key")" \
                "DATABASE_URL=postgresql://litellm:$(<"$state/secrets/database-password")@litellm-postgres:5432/litellm" \
                "CLAUDE_BRIDGE_KEY=$(<"$state/secrets/bridge-key")" \
                "GENERIC_CLIENT_SECRET=$(<"$CREDENTIALS_DIRECTORY/${cfg.oidc.clientSecretCredential}")" \
                > ${runtime}/litellm.env
              jq --rawfile key "$state/secrets/bridge-key" '.access."api-keys" = [$key | rtrimstr("\n")]' \
                ${bridgeConfig} > ${runtime}/claude-bridge.json
            '';
          };
          ${container.litellm-postgres.serviceName} = { requires = attach; after = attach; };
          ${container.claude-bridge.serviceName} = { requires = attach; after = attach; };
          ${container.litellm.serviceName} = {
            requires = attach;
            after = attach;
            wants = [ "${container.claude-bridge.serviceName}.service" ]; # Reached per request; its restarts need not restart LiteLLM.
            serviceConfig.RestartSec = "5s"; # Retries until PostgreSQL accepts the password sync.
            # POSTGRES_PASSWORD_FILE only initializes new databases; the image trusts its local socket.
            preStart = lib.mkBefore ''
              printf "ALTER ROLE litellm PASSWORD '%s';\n" "$(<${runtime}/database-password)" |
                ${lib.getExe config.virtualisation.docker.package} exec -i litellm-postgres psql -v ON_ERROR_STOP=1 -q -U litellm -d litellm
            '';
          };
        };
        environment.etc."ai-gateway/claude-enrollment.json".source = bridgeConfig;
      }
      # Teleport users off the tailnet reach LiteLLM as an app over the proxy network.
      (lib.optionalAttrs (options ? deployment.teleport-control-plane) {
        deployment.teleport-control-plane = {
          apps = [{ name = "ai-gateway"; uri = "http://litellm:4000"; labels.access = "ai-gateway"; }];
          startupResources = [{ kind = "role"; version = "v7"; metadata.name = "ai-gateway"; spec.allow.app_labels.access = "ai-gateway"; }];
        };
      }) ]);
    };
}
