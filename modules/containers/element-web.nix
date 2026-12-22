{
  flake.modules.nixos.element-web =
    { config, lib, ... }:
    let
      cfg = config.deployment.element-web;
      homeserver = { "m.homeserver".base_url = "https://${cfg.homeserverDomain}"; };
      jsonFile = name: value: builtins.toFile name (builtins.toJSON value);
      settings = jsonFile "element-web-config.json" {
        default_server_config = homeserver;
        disable_custom_urls = true;
      };
      discovery = jsonFile "matrix-client-discovery.json" homeserver;
    in
    {
      options.deployment.element-web = {
        homeserverDomain = lib.mkOption {
          type = lib.types.str;
          description = "HTTPS hostname for the Matrix client API.";
        };
      };

      config = {
        assertions = [
          {
            assertion = config.virtualisation.docker.enable && config.virtualisation.oci-containers.backend == "docker";
            message = "Element Web requires Docker and the Docker OCI backend.";
          }
        ];

        virtualisation.oci-containers.containers.element-web = {
          image = "vectorim/element-web:v1.12.35";
          volumes = [ "${settings}:/app/config.json:ro" "${discovery}:/app/.well-known/matrix/client:ro" ];
        };
      };
    };
}
