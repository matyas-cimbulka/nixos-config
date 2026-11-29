{ config, ... }:
let cli = config.flake.packages.x86_64-linux.opensandbox-cli; in {
  flake.modules.nixos.opensandbox = { config, lib, pkgs, ... }:
    let
      cfg = config.deployment.opensandbox;
      state = cfg.stateDirectory;
      keyFile = "${state}/operator.env";
      settings = builtins.toFile "opensandbox.toml" ''
        [server]
        host = "127.0.0.1"
        port = 8080
        [runtime]
        type = "docker"
        execd_image = "opensandbox/execd:v1.1.0"
        [secure_runtime]
        type = "kata"
        docker_runtime = "kata"
        [docker]
        network_mode = "bridge"
        publish_host = "127.0.0.1"
        host_ip = "127.0.0.1"
        no_new_privileges = true
        drop_capabilities = ["AUDIT_WRITE", "MKNOD", "NET_ADMIN", "NET_RAW", "SYS_ADMIN", "SYS_MODULE", "SYS_PTRACE", "SYS_TIME", "SYS_TTY_CONFIG"]
        [storage]
        allowed_host_paths = [${builtins.toJSON "${state}/workspaces"}]
        [store]
        type = "sqlite"
        path = "/state/opensandbox.db"
        [ingress]
        mode = "direct"
      '';
    in {
      options.deployment.opensandbox = {
        stateDirectory = lib.mkOption { type = lib.types.strMatching "/[a-zA-Z0-9/_-]+"; description = "Root-owned persistent directory for service state and workspaces."; };
        images = lib.mkOption { type = lib.types.listOf lib.types.package; description = "Local dockerTools image archives to load before the server starts."; };
      };
      config = {
        assertions = [{
          assertion = config.virtualisation.docker.enable && config.virtualisation.oci-containers.backend == "docker"
            && config.virtualisation.docker.daemon.settings.runtimes ? kata;
          message = "OpenSandbox requires Docker Engine, the Docker OCI backend and a registered kata runtime.";
        }];
        users.groups.opensandbox-operators = {};
        environment.etc."opensandbox/config.toml".source = settings;
        environment.systemPackages = [ (pkgs.writeShellScriptBin "osb" ''
          set -eu
          # This root-owned file is also Docker's environment file; never trace its contents.
          source ${keyFile}
          export OPEN_SANDBOX_API_KEY="$OPENSANDBOX_SERVER_API_KEY" OPEN_SANDBOX_DOMAIN=127.0.0.1:8080
          exec ${cli}/bin/osb "$@"
        '') ];
        virtualisation.oci-containers.containers.opensandbox = {
          image = "opensandbox/server:release-1.2.1@sha256:07f9b39adb8cadf68357dd1b86367068210e960fc4cb50e11b75176387557ea7";
          extraOptions = [ "--network=host" ];
          environmentFiles = [ keyFile ];
          volumes = [ "/etc/opensandbox/config.toml:/etc/opensandbox/config.toml:ro" "/var/run/docker.sock:/var/run/docker.sock" "${state}/db:/state" "${state}/workspaces:${state}/workspaces" ];
        };
        systemd.services = {
          opensandbox-prepare = {
            requires = [ "docker.service" ];
            after = [ "docker.service" ];
            partOf = [ "docker.service" ];
            unitConfig.RequiresMountsFor = [ state ];
            serviceConfig = { Type = "oneshot"; RemainAfterExit = true; UMask = "0077"; };
            path = [ pkgs.coreutils pkgs.openssl config.virtualisation.docker.package ];
            script = ''
              install -d -m 0750 -o root -g opensandbox-operators ${state}
              install -d -m 0700 ${state}/db
              install -d -m 0770 -o root -g opensandbox-operators ${state}/workspaces
              if ! test -s ${keyFile}; then
                key=$(openssl rand -hex 32)
                printf 'OPENSANDBOX_SERVER_API_KEY=%s\n' "$key" > ${keyFile}.new
                chgrp opensandbox-operators ${keyFile}.new
                chmod 0440 ${keyFile}.new
                mv -T ${keyFile}.new ${keyFile}
              fi
              ${lib.concatMapStringsSep "\n" (image: "docker image load --input ${image}") cfg.images}
            '';
          };
          docker-opensandbox = {
            requires = [ "opensandbox-prepare.service" ];
            after = [ "opensandbox-prepare.service" ];
          };
        };
      };
    };
}
