{
  flake.modules.nixos.teleport-control-plane =
    { config, lib, pkgs, ... }:
    let
      cfg = config.deployment.teleport-control-plane;
      containers = config.virtualisation.oci-containers.containers;
      originDirectory = "/run/teleport-origin-tls";
      # A document marker tells Teleport's YAML-or-JSON decoder this is a YAML stream.
      startupResources = builtins.toFile "teleport-enrollment.json" (
        "---\n" + lib.concatMapStringsSep "\n---\n" builtins.toJSON cfg.startupResources
      );
      containerResources = "/etc/teleport/enrollment.json";
      applyStartupResources = cfg.startupResources != [];
      # Teleport accepts JSON as YAML; toFile keeps the non-secret config directly inspectable.
      configFile = builtins.toFile "teleport.yaml" (builtins.toJSON {
        version = "v3";
        auth_service = {
          enabled = true;
          listen_addr = "127.0.0.1:3025";
          cluster_name = cfg.domain;
          proxy_listener_mode = "multiplex";
          authentication = {
            type = "local";
            second_factors = [ "webauthn" ];
            passwordless = true;
            connector_name = "passwordless";
            webauthn.rp_id = cfg.domain;
          };
        };
        proxy_service = {
          enabled = true;
          web_listen_addr = "0.0.0.0:3080";
          public_addr = "${cfg.domain}:443";
          https_keypairs = [{ cert_file = "/etc/teleport/origin/cert.pem"; key_file = "/etc/teleport/origin/key.pem"; }];
        };
        ssh_service.enabled = false;
      });
    in
    {
      options.deployment.teleport-control-plane = {
        domain = lib.mkOption {
          type = lib.types.strMatching "[a-z0-9-]+(\\.[a-z0-9-]+)+";
          description = "Public DNS hostname of the Teleport proxy and WebAuthn relying party.";
        };
        startupResources = lib.mkOption {
          type = lib.types.listOf (lib.types.attrsOf (pkgs.formats.json {}).type);
          default = [];
          description = "Public Teleport resources applied at startup. Do not include secrets.";
        };
        originTls = {
          certificateFile = lib.mkOption {
            type = lib.types.strMatching "/run/.+";
            description = "Runtime path to the certificate the proxy presents to Traefik. The deployment supplies the file and startup ordering.";
          };
          keyFile = lib.mkOption {
            type = lib.types.strMatching "/run/.+";
            description = "Runtime path to that certificate's private key.";
          };
        };
        dataVolume = lib.mkOption {
          type = lib.types.str;
          description = "Docker volume name or host directory for persistent Teleport state.";
        };
      };

      config = {
        assertions = [
          {
            assertion = config.virtualisation.docker.enable && config.virtualisation.oci-containers.backend == "docker";
            message = "The Teleport control plane requires Docker and the Docker OCI backend.";
          }
        ];
        virtualisation.oci-containers.containers.teleport-control-plane = {
          image = "public.ecr.aws/gravitational/teleport-distroless:18.11.10";
          entrypoint = "/usr/local/bin/teleport";
          volumes = [ "${configFile}:/etc/teleport/teleport.yaml:ro" "${cfg.dataVolume}:/var/lib/teleport" "${originDirectory}:/etc/teleport/origin:ro" ]
            ++ lib.optional applyStartupResources "${startupResources}:${containerResources}:ro";
          cmd = [ "start" "--config=/etc/teleport/teleport.yaml" ]
            ++ lib.optional applyStartupResources "--apply-on-startup=${containerResources}";
        };

        systemd.services.${containers.teleport-control-plane.serviceName} = {
          unitConfig.RequiresMountsFor = lib.optional (lib.hasPrefix "/" cfg.dataVolume) cfg.dataVolume;
          preStart = ''
            install -d -m 0700 ${originDirectory}
            install -m 0400 ${cfg.originTls.certificateFile} ${originDirectory}/cert.pem
            install -m 0400 ${cfg.originTls.keyFile} ${originDirectory}/key.pem
          '';
        };
      };
    };
}
