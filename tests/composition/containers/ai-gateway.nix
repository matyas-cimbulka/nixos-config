{ config, lib, compositionHelpers, ... }:
let
  inherit (compositionHelpers) mkSystem extend check;
  modules = config.flake.modules.nixos;
  system = mkSystem [ modules.docker modules.docker-proxy modules.traefik modules.ai-gateway ] { deployment = {
    docker-proxy = { subnet = "172.30.0.0/24"; gateway = "172.30.0.1"; };
    traefik = {
      portsByInterface = { lan0 = [ 443 ]; tailscale0 = [ 443 ]; };
      dnsServer = "1.1.1.1"; acmeEmail = "admin@example.invalid";
      environmentFile = "/run/test-secrets/traefik.env";
    };
    ai-gateway = {
      enable = true;
      host = "ai.example.invalid";
      stateDirectory = "/var/lib/test-ai";
      oidc = { issuer = "https://id.example.invalid"; clientId = "test"; adminSubject = "test-subject"; clientSecretCredential = "test-oidc"; };
    };
  }; };
  active = system.config;
  inactive = (extend system { deployment.ai-gateway.enable = lib.mkForce false; }).config;
  containers = c: c.virtualisation.oci-containers.containers;
  c = containers active;
  units = active.systemd.services;
  liteSettings = builtins.fromJSON (builtins.readFile (lib.removeSuffix ":/etc/litellm.json:ro"
    (lib.findFirst (lib.hasSuffix ":/etc/litellm.json:ro") (throw "LiteLLM must mount its configuration read-only.") c.litellm.volumes)));
in
{
  flake.lib.compositionTests.ai-gateway = {
    backends-are-not-published = check "The gateway requires three running backends, none published on the host."
      (lib.all (name: c ? ${name} && c.${name}.ports == []) [ "litellm" "litellm-postgres" "claude-bridge" ]);
    one-router-for-dashboard-and-inference = check "One HTTPS router must send every client for the host to LiteLLM, which authenticates."
      (active.deployment.traefik.dynamicConfig.http.routers == {
        ai-gateway = {
          rule = "Host(`ai.example.invalid`)";
          entryPoints = [ "websecure" ];
          service = "ai-gateway";
          observability = { accessLogs = false; tracing = false; };
        };
      } && c.traefik.ports == [ "443:443" ]);
    models-route-by-provider-prefix = check "Wildcards must send claude-* to the bridge and gpt-*/codex-* to ChatGPT, with model discovery."
      (liteSettings.model_list == [
        { model_name = "claude-*"; litellm_params = { model = "anthropic/claude-*"; api_base = "http://claude-bridge:8317"; api_key = "os.environ/CLAUDE_BRIDGE_KEY"; }; }
        { model_name = "gpt-*"; litellm_params.model = "chatgpt/gpt-*"; model_info.mode = "responses"; }
        { model_name = "codex-*"; litellm_params.model = "chatgpt/codex-*"; model_info.mode = "responses"; }
      ] && liteSettings.litellm_settings.check_provider_endpoint);
    internal-secrets-generated-on-volume = check "Internal secrets must be generated on the gateway volume and converge on an existing database unattended."
      (let prepare = units.ai-gateway-prepare; lite = units.${c.litellm.serviceName}; in
        lib.hasInfix "openssl rand -hex 32" prepare.script
        && prepare.serviceConfig.ImportCredential == [ "test-oidc" ]
        && lib.hasInfix "$CREDENTIALS_DIRECTORY/test-oidc" prepare.script
        && prepare.serviceConfig.RuntimeDirectory == "ai-gateway"
        && lib.hasInfix "ALTER ROLE litellm PASSWORD" lite.preStart && lite.serviceConfig.RestartSec == "5s"
        && c.litellm.environmentFiles == [ "/run/ai-gateway/litellm.env" ]
        && c.litellm-postgres.environment.POSTGRES_PASSWORD_FILE == "/run/ai-gateway/database-password"
        && builtins.elem "/run/ai-gateway/claude-bridge.json:/bridge.json:ro" c.claude-bridge.volumes);
    networks-follow-repo-pattern = check "LiteLLM joins proxy; PostgreSQL stays on an internal network; only LiteLLM reaches the bridge."
      (let networks = units.ai-gateway-networks.script; in
        c.litellm.networks == [ "proxy" "litellm-db" "claude-bridge" ]
        && c.litellm-postgres.networks == [ "litellm-db" ] && c.claude-bridge.networks == [ "claude-bridge" ]
        && lib.hasInfix "docker network create --internal litellm-db" networks
        && lib.hasInfix "{{.Internal}}' litellm-db)\" = true" networks);
    dashboard-uses-sso-only = check "LiteLLM must send the root and the UI login straight to Pocket ID SSO."
      (let env = c.litellm.environment; in
        env.PROXY_BASE_URL == "https://ai.example.invalid" && env.AUTO_REDIRECT_UI_LOGIN_TO_SSO == "true"
        && env.DOCS_URL == "/docs" && env.ROOT_REDIRECT_URL == "/ui");
    inactive-removes-stack = check "Turning the gateway off must leave no backends or routers."
      (!((containers inactive) ? litellm) && !(inactive.deployment.traefik.dynamicConfig ? http));
  };
}
