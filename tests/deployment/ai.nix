{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring extendHost withKey;
  ai = guest "ai";
  containers = ai.virtualisation.oci-containers.containers;
  enrolled = withKey "ai";
in
{
  flake.lib.deploymentTests.ai = {
    ai-gateway-credential-wiring = credentialWiring {
      vm = "ai"; service = "ai-gateway-prepare"; name = "litellm-oidc-client-secret";
      source = host.sops.secrets.litellm-oidc-client-secret.path;
      consumedPaths = lib.optional
        (lib.hasInfix "$CREDENTIALS_DIRECTORY/litellm-oidc-client-secret" ai.systemd.services.ai-gateway-prepare.script)
        "/run/credentials/ai-gateway-prepare.service/litellm-oidc-client-secret";
    };
    secrets-follow-the-gateway = check "Jupiter must provision the gateway's secrets only while the AI VM enables it."
      (let off = extendHost { microvm.vms.ai.config.deployment.ai-gateway.enable = lib.mkForce false; }; in
        ai.deployment.ai-gateway.enable && host.sops.secrets ? litellm-oidc-client-secret
        && !(off.host.sops.secrets ? litellm-oidc-client-secret));
    publishes-only-litellm = check "Only LiteLLM may be reachable from outside the AI VM."
      (containers.litellm.ports == [ "4000:4000" ]
        && containers.litellm-postgres.ports == [] && containers.claude-bridge.ports == []);
    inference-through-teleport = check "An enrolled AI VM must serve LiteLLM as an app that the ai-gateway role opens."
      ((enrolled.guest "ai").services.teleport.settings.app_service == {
          enabled = true;
          apps = [{ name = "ai-gateway"; uri = "http://127.0.0.1:4000"; labels.access = "ai-gateway"; }];
        }
        && builtins.elem { kind = "role"; version = "v7"; metadata.name = "ai-gateway"; spec.allow.app_labels.access = "ai-gateway"; }
          enrolled.startupResources
        && (enrolled.token "ai").spec.roles == [ "Node" "App" ]);
    state-has-its-own-volume = check "The AI gateway needs a dedicated persistent volume."
      (lib.any (volume: volume.mountPoint == ai.deployment.ai-gateway.stateDirectory) ai.microvm.volumes);
  };
}
