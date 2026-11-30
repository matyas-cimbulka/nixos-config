{ config, ... }:
let cli = config.flake.packages.x86_64-linux.opensandbox-cli; in {
  flake.modules.nixos.opensandbox = { config, lib, pkgs, ... }:
    let
      cfg = config.deployment.opensandbox;
      state = cfg.stateDirectory;
      keyFile = "${state}/operator.env";
      agentUnit = "sandbox-ssh-agent";
      agentSocket = "/run/${agentUnit}/agent.sock";
      osb = pkgs.writeShellScriptBin "osb" ''
        set -eu
        # This root-owned file is also Docker's environment file; never trace its contents.
        source ${keyFile}
        export OPEN_SANDBOX_API_KEY="$OPENSANDBOX_SERVER_API_KEY" OPEN_SANDBOX_DOMAIN=127.0.0.1:8080
        exec ${cli}/bin/osb "$@"
      '';
      enrollment = cfg.personalTeleport;
      personalCreate = pkgs.writeShellApplication {
        name = "osb-personal-create";
        runtimeInputs = [ osb pkgs.coreutils pkgs.curl pkgs.jq config.virtualisation.docker.package ];
        runtimeEnv = {
          TELEPORT_PROXY = enrollment.proxyServer;
          ISSUER_URL = enrollment.issuerUrl;
        };
        text = builtins.readFile ../../scripts/osb-personal-create.sh;
      };
      personalLauncher = pkgs.writeShellScriptBin "osb-personal" ''
        exec /run/wrappers/bin/sudo -n -- ${personalCreate}/bin/osb-personal-create "$@"
      '';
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
        images = lib.mkOption {
          type = lib.types.attrsOf lib.types.package;
          description = "Named local dockerTools images to preload and publish as /etc/opensandbox/<name>-image.";
        };
        personalTeleport = lib.mkOption {
          type = lib.types.nullOr (lib.types.submodule {
            options = {
              proxyServer = lib.mkOption {
                type = lib.types.nonEmptyStr;
                description = "Teleport proxy host:port.";
              };
              issuerUrl = lib.mkOption {
                type = lib.types.strMatching "https://[a-z0-9.-]+:[0-9]+";
                description = "Private HTTPS enrollment issuer, authenticated with the runner's boot credentials.";
              };
            };
          });
          default = null;
          description = "Enrollment settings for personal sandboxes; null disables the managed launcher.";
        };
        sshAgent = {
          enable = lib.mkEnableOption "the trusted-side sandbox SSH agent";
          keyCredentials = lib.mkOption {
            type = lib.types.nonEmptyListOf (lib.types.strMatching "[A-Za-z0-9][A-Za-z0-9_-]*");
            description = "Systemd credential names for private keys delivered to the runner at boot.";
          };
        };
      };
      config = {
        assertions = [{
          assertion = config.virtualisation.docker.enable && config.virtualisation.oci-containers.backend == "docker"
            && config.virtualisation.docker.daemon.settings.runtimes ? kata;
          message = "OpenSandbox requires Docker Engine, the Docker OCI backend and a registered kata runtime.";
        } {
          assertion = enrollment == null || cfg.images ? personal;
          message = "OpenSandbox's personal Teleport launcher requires a personal image.";
        }];
        users = {
          groups.opensandbox-operators = {};
          groups.${agentUnit} = lib.mkIf cfg.sshAgent.enable {};
          users.${agentUnit} = lib.mkIf cfg.sshAgent.enable {
            isSystemUser = true;
            group = agentUnit;
          };
        };
        systemd.sockets.${agentUnit} = lib.mkIf cfg.sshAgent.enable {
          description = "Local socket for the trusted sandbox SSH agent";
          listenStreams = [ agentSocket ];
          socketConfig = {
            SocketUser = agentUnit;
            SocketGroup = agentUnit;
            SocketMode = "0600";
          };
        };
        environment.etc = { "opensandbox/config.toml".source = settings; }
          // lib.mapAttrs' (name: image: lib.nameValuePair "opensandbox/${name}-image" {
            text = "${image.imageName}:${image.imageTag}\n";
          }) cfg.images;
        environment.systemPackages = [ osb ] ++ lib.optional (enrollment != null) personalLauncher;
        virtualisation.oci-containers.containers.opensandbox = {
          image = "opensandbox/server:release-1.2.1@sha256:07f9b39adb8cadf68357dd1b86367068210e960fc4cb50e11b75176387557ea7";
          extraOptions = [ "--network=host" ];
          environmentFiles = [ keyFile ];
          volumes = [ "/etc/opensandbox/config.toml:/etc/opensandbox/config.toml:ro" "/var/run/docker.sock:/var/run/docker.sock" "${state}/db:/state" "${state}/workspaces:${state}/workspaces" ];
        };
        systemd.services = {
          ${agentUnit} = lib.mkIf cfg.sshAgent.enable {
            description = "Trusted sandbox SSH agent";
            wantedBy = [ "multi-user.target" ];
            requires = [ "${agentUnit}.socket" ];
            after = [ "${agentUnit}.socket" ];
            environment = {
              SSH_AUTH_SOCK = agentSocket;
              SSH_ASKPASS_REQUIRE = "never";
            };
            serviceConfig = {
              Type = "exec";
              User = agentUnit;
              Group = agentUnit;
              ImportCredential = cfg.sshAgent.keyCredentials;
              ExecStart = ''${pkgs.openssh}/bin/ssh-agent -D -P ""'';
              ExecStartPost = map (name: "${pkgs.openssh}/bin/ssh-add -q %d/${name}") cfg.sshAgent.keyCredentials;
              TimeoutStartSec = "15s";
              PrivateNetwork = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              NoNewPrivileges = true;
              UMask = "0077";
            };
          };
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
              ${lib.concatMapStringsSep "\n" (image: "docker image load --input ${image}") (lib.attrValues cfg.images)}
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
