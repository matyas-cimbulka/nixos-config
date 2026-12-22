{ config, ... }:
let
  flakeConfig = config;
in
{
  flake.modules.nixos.jupiter-microvms =
    { config, lib, ... }:
    let
      publicKeys = config.deployment.teleportEnrollmentPublicKeys;
      machines = lib.mapAttrs (_: vm: vm.config.config) config.microvm.vms // { jupiter = config; };
      # These machines still use the keys stored under their old names.
      keyOwners = { jupiter = "tycho"; dns = "anderson"; ingress = "behemoth"; monitoring = "thoth"; };
      grafanaMcpEnabled = machines.monitoring.deployment.grafana.mcp.enable && machines.monitoring.services.grafana.enable;
      grafanaMcpTools = [
        "search_dashboards" "get_dashboard_by_uid" "get_dashboard_panel_queries"
        "get_dashboard_property" "get_dashboard_summary" "list_datasources" "get_datasource"
        "query_prometheus" "list_prometheus_metric_metadata" "list_prometheus_metric_names"
        "list_prometheus_label_names" "list_prometheus_label_values"
        "query_loki_logs" "list_loki_label_names" "list_loki_label_values"
      ];
      grafanaMcpResources = lib.optionals grafanaMcpEnabled (lib.concatMap (suffix:
        let name = "grafana-mcp-${suffix}";
        in [{
          kind = "role";
          version = "v8";
          metadata = { inherit name; };
          spec.allow = {
            app_labels.access = "grafana-mcp";
            mcp.tools = grafanaMcpTools ++ lib.optional (suffix == "repo") "update_dashboard";
          };
        } {
          kind = "bot";
          version = "v1";
          metadata = { inherit name; };
          spec.roles = [ name ];
        }]
      ) [ "repo" "debug" ]);
      hookshotBot = "grafana-hookshot";
      hookshotKey = "hookshot-tbot-key";
      hookshotPublicKey = config.deployment.grafanaHookshotPublicKey;
      hookshotEnabled = hookshotPublicKey != null;
      hookshotApp = "hookshot-webhook";
      hookshotResources = lib.optionals hookshotEnabled [{
        kind = "role";
        version = "v7";
        metadata.name = hookshotBot;
        spec.allow.app_labels.access = hookshotApp;
      } {
        kind = "bot";
        version = "v1";
        metadata.name = hookshotBot;
        spec.roles = [ hookshotBot ];
      } {
        kind = "token";
        version = "v2";
        metadata.name = hookshotBot;
        spec = {
          roles = [ "Bot" ];
          bot_name = hookshotBot;
          join_method = "bound_keypair";
          bound_keypair = {
            onboarding.initial_public_key = hookshotPublicKey;
            recovery.mode = "insecure";
          };
        };
      }];
      hasKey = name: (publicKeys.${name} or null) != null;
      enroll = name: hasKey name && machines.${name}.services.teleport.enable;
      tokenName = name: "${name}-node";
      secretName = name: "${name}-teleport-enrollment-key";
      privateKeyFile = "/run/credentials/teleport.service/teleport-join-key";
      teleportDomain = machines.access.deployment.teleport-control-plane.domain;
      proxyServer = "${teleportDomain}:443";
      internalDomain = lib.head (lib.toList config.services.dnsmasq.settings.domain);
      monitoringHost = "monitoring.${internalDomain}";
      lokiEndpoint = "http://${monitoringHost}:3100/loki/api/v1/push";
      matrixOidcCredential = "synapse-oidc-client-secret";
      originCertificate = "/run/teleport-origin/cert.pem";
      tunnelCredential = "cloudflare-tunnel-token";
      tunnelEnabled = machines.ingress.deployment.cloudflare-tunnel.enable;
      aiEnabled = machines.ai.deployment.ai-gateway.enable;
      aiOidcCredential = "litellm-oidc-client-secret";
      aiResources = lib.optional aiEnabled {
        kind = "role";
        version = "v7";
        metadata.name = "ai-gateway";
        spec.allow.app_labels.access = "ai-gateway";
      };

      # Credentials each VM receives, by name, with their source on Jupiter.
      secret = name: { ${name} = config.sops.secrets.${name}.path; };
      template = name: { ${name} = config.sops.templates.${name}.path; };
      origin = file: { "teleport-origin-${file}.pem" = "/var/lib/teleport-origin-tls/${file}.pem"; };
      vmCredentials = lib.mapAttrs (name: credentials: lib.mergeAttrsList (credentials
        ++ lib.optional (enroll name) { teleport-join-key = config.sops.secrets.${secretName name}.path; })) {
          dns = [ (secret "tailscale-vm-oauth") ];
          ingress = [ (secret "tailscale-vm-oauth") (template "cloudflare-dns.env") (origin "cert") ]
            ++ lib.optional tunnelEnabled (secret tunnelCredential);
          identity = [ (template "pocket-id.env") ];
          access = [ (origin "cert") (origin "key") ];
          matrix = [ (secret matrixOidcCredential) ];
          ai = lib.optional aiEnabled (secret aiOidcCredential);
          monitoring = [ (secret "grafana-secret-key") (secret "grafana-oidc-client-secret") ]
            ++ lib.optional grafanaMcpEnabled (secret "grafana-mcp-token")
            ++ lib.optional hookshotEnabled (secret hookshotKey);
        };

      # What every VM needs from its place on this host.
      vmOnJupiter = name: { config, ... }: {
        imports = [ flakeConfig.flake.modules.nixos."${name}-vm" ];

        deployment = {
          alloy = {
            inherit lokiEndpoint;
            tempoEndpoint = "${monitoringHost}:4317";
          };
          teleport-node = { inherit proxyServer; };
          teleport-enrollment = { tokenName = tokenName name; inherit privateKeyFile; };
        };
        services = {
          teleport = {
            enable = lib.mkIf (!hasKey name) false;
            settings.teleport.nodename = lib.mkIf config.services.teleport.enable "${name}.jupiter";
          };
          tailscale.authKeyFile = lib.mkIf config.services.tailscale.enable
            "/run/credentials/tailscaled-autoconnect.service/tailscale-vm-oauth";
        };
        systemd = {
          # Jupiter's DNS knows the VMs and sends Teleport's public name to ingress.
          network.networks.lan = {
            domains = [ "~${internalDomain}" "~${teleportDomain}" ];
            networkConfig.DNSDefaultRoute = lib.mkIf (!config.services.tailscale.enable) true;
          };
          services = {
            teleport = lib.mkIf (enroll name) {
              serviceConfig.ImportCredential = [ "teleport-join-key" ];
            };
            tailscaled-autoconnect = lib.mkIf config.services.tailscale.enable {
              serviceConfig.ImportCredential = [ "tailscale-vm-oauth" ];
            };
          };
        };
        microvm.credentialFiles = lib.mapAttrs
          (credential: _: "/run/credentials/microvm@${name}.service/${credential}") vmCredentials.${name};
      };
      tokens = lib.concatMap (name: lib.optional (enroll name) {
        kind = "token";
        version = "v2";
        metadata.name = tokenName name;
        spec = {
          roles = [ "Node" ] ++ lib.optional (machines.${name}.services.teleport.settings.app_service.enabled or false) "App";
          join_method = "bound_keypair";
          bound_keypair = {
            onboarding.initial_public_key = publicKeys.${name};
            recovery.mode = "insecure";
          };
        };
      }) (builtins.attrNames machines);
    in
    {
      options.deployment.enableGrafanaMcp = lib.mkEnableOption "the Grafana MCP deployment on the monitoring VM";
      options.deployment.grafanaHookshotPublicKey = lib.mkOption {
        type = lib.types.nullOr (lib.types.strMatching "ssh-ed25519 [A-Za-z0-9+/]+={0,2}");
        default = null;
        description = "Public bound key for the monitoring VM's dedicated Grafana-to-Hookshot Teleport bot; null disables the tunnel.";
      };
      options.deployment.teleportEnrollmentPublicKeys = lib.mkOption {
        type = lib.types.attrsOf (lib.types.nullOr (lib.types.strMatching "ssh-ed25519 [A-Za-z0-9+/]+={0,2}"));
        default = {};
        description = "Public Teleport enrollment keys for Jupiter and its guests. Missing or null keys leave the corresponding agents disabled.";
      };

      config = {
      services = {
        teleport.enable = lib.mkIf (!hasKey "jupiter") false;
        dnsmasq.settings.cname = [ "${teleportDomain},ingress.${internalDomain}" ];
      };
      deployment = {
        alloy = { inherit lokiEndpoint; };
        teleport-node = { inherit proxyServer; labels.type = "server"; };
        teleport-enrollment = { tokenName = tokenName "jupiter"; inherit privateKeyFile; };
      };
      sops = {
        secrets = {
          tailscale-vm-oauth = { };
          cloudflare-dns-api-token = { };
          ${tunnelCredential} = lib.mkIf tunnelEnabled { };
          pocket-id-encryption-key = { };
          pocket-id-smtp-password = { };
          ${matrixOidcCredential} = { };
          grafana-secret-key = { };
          grafana-oidc-client-secret = { };
          grafana-mcp-token = lib.mkIf grafanaMcpEnabled { };
          ${hookshotKey} = lib.mkIf hookshotEnabled { };
          ${aiOidcCredential} = lib.mkIf aiEnabled { };
        } // lib.mapAttrs' (name: _: lib.nameValuePair (secretName name) (lib.mkIf (enroll name) {
          key = secretName (keyOwners.${name} or name);
        })) machines;
        templates = {
          "cloudflare-dns.env" = {
            mode = "0400";
            content = ''
              CF_DNS_API_TOKEN=${config.sops.placeholder.cloudflare-dns-api-token}
            '';
          };
          "pocket-id.env" = {
            mode = "0400";
            content = ''
              ENCRYPTION_KEY=${config.sops.placeholder.pocket-id-encryption-key}
              SMTP_PASSWORD=${config.sops.placeholder.pocket-id-smtp-password}
            '';
          };
        };
      };

      microvm.vms = lib.mapAttrs (name: module: { config.imports = [ (vmOnJupiter name) module ]; }) {
        dns = { };

        ingress = { config, ... }: {
          deployment = {
            cloudflare-tunnel.tokenFile = "/run/credentials/cloudflared-tunnel.service/${tunnelCredential}";
            traefik.environmentFile = "/run/credentials/docker-traefik.service/cloudflare-dns.env";
          };
          systemd.services = {
            cloudflared-tunnel = lib.mkIf config.deployment.cloudflare-tunnel.enable {
              serviceConfig.ImportCredential = [ tunnelCredential ];
            };
            docker-traefik = {
              serviceConfig.ImportCredential = [ "cloudflare-dns.env" "teleport-origin-cert.pem" ];
              preStart = ''
                install -D -m 0444 /run/credentials/docker-traefik.service/teleport-origin-cert.pem ${originCertificate}
              '';
            };
          };
          virtualisation.oci-containers.containers.traefik.volumes = [ "${originCertificate}:/etc/traefik/teleport-origin.pem:ro" ];
        };

        identity = {
          deployment.pocket-id.environmentFile = "/run/credentials/docker-pocket-id.service/pocket-id.env";
          systemd.services.docker-pocket-id.serviceConfig.ImportCredential = [ "pocket-id.env" ];
        };

        access = {
          deployment.teleport-control-plane = {
            originTls = {
              certificateFile = "/run/credentials/docker-teleport-control-plane.service/teleport-origin-cert.pem";
              keyFile = "/run/credentials/docker-teleport-control-plane.service/teleport-origin-key.pem";
            };
            startupResources = [{
              kind = "role";
              version = "v7";
              metadata.name = "matyas-ssh";
              spec.allow = {
                logins = [ "matyas" ];
                node_labels."*" = "*";
              };
            } {
              kind = "user";
              version = "v2";
              metadata.name = "matyas";
              spec.roles = [ "editor" "auditor" "matyas-ssh" ] ++ lib.optional grafanaMcpEnabled "grafana-mcp-repo"
                ++ lib.optional aiEnabled "ai-gateway";
            }] ++ tokens ++ grafanaMcpResources ++ hookshotResources ++ aiResources;
          };
          systemd.services.docker-teleport-control-plane.serviceConfig.ImportCredential =
            [ "teleport-origin-cert.pem" "teleport-origin-key.pem" ];
        };

        matrix = {
          deployment.mas.clientSecretFile = "/run/credentials/docker-mas.service/${matrixOidcCredential}";
          systemd.services.docker-mas.serviceConfig.ImportCredential = [ matrixOidcCredential ];
        };

        ai.deployment.ai-gateway.oidc.clientSecretCredential = aiOidcCredential;

        monitoring = { config, ... }: let
          unit = "grafana-hookshot-tunnel";
          settings = builtins.toFile "grafana-hookshot-tbot.json" (builtins.toJSON {
            version = "v2";
            proxy_server = proxyServer;
            onboarding = {
              join_method = "bound_keypair";
              token = hookshotBot;
              bound_keypair.static_private_key_path = "/run/credentials/${unit}.service/${hookshotKey}";
            };
            storage = { type = "directory"; path = "/var/lib/${unit}"; };
            services = [{ type = "application-tunnel"; app_name = hookshotApp; listen = "tcp://127.0.0.1:9900"; }];
          });
        in {
          deployment.grafana = {
            secretKeyFile = "/run/credentials/grafana.service/grafana-secret-key";
            oauthClientSecretFile = "/run/credentials/grafana.service/grafana-oidc-client-secret";
            mcp = {
              enable = machines.jupiter.deployment.enableGrafanaMcp;
              tokenFile = "/run/credentials/grafana-mcp.service/grafana-mcp-token";
            };
          };

          systemd.services = {
            grafana = lib.mkIf config.services.grafana.enable {
              serviceConfig.ImportCredential = [ "grafana-secret-key" ]
              ++ lib.optionals (!config.deployment.grafana.overrideOAuthIntegration) [ "grafana-oidc-client-secret" ];
            };
            grafana-mcp = lib.mkIf grafanaMcpEnabled {
              serviceConfig.ImportCredential = [ "grafana-mcp-token" ];
            };
            ${unit} = lib.mkIf hookshotEnabled {
              description = "Teleport application tunnel for Grafana Matrix alerts";
              wantedBy = [ "multi-user.target" ];
              wants = [ "network-online.target" ];
              after = [ "network-online.target" ];
              environment.TBOT_CONFIG_FILE = toString settings;
              serviceConfig = {
                ExecStart = "${config.services.teleport.package}/bin/tbot start --config ${settings}";
                ImportCredential = [ hookshotKey ];
                StateDirectory = unit;
                StateDirectoryMode = "0700";
                Restart = "on-failure";
                RestartSec = "5s";
              };
            };
          };
          microvm.volumes = lib.optional hookshotEnabled {
            image = "monitoring-grafana-hookshot-tbot.img";
            mountPoint = "/var/lib/${unit}";
            size = 128;
          };
        };
      };

      systemd.services = {
        teleport = lib.mkIf (enroll "jupiter") {
          requires = [ "sops-install-secrets.service" ];
          after = [ "sops-install-secrets.service" ];
          serviceConfig.LoadCredential = [ "teleport-join-key:${config.sops.secrets.${secretName "jupiter"}.path}" ];
        };

        # VMs wait for these at boot. `wants`, because `requires` would restart every VM with them.
        "microvm@" = {
          wants = [ "dnsmasq.service" ];
          after = [ "dnsmasq.service" ];
        };
      } // lib.mapAttrs' (name: credentials:
        let sources = [ "sops-install-secrets.service" ]
          ++ lib.optional (credentials ? "teleport-origin-cert.pem") "teleport-origin-tls.service";
        in lib.nameValuePair "microvm@${name}" {
          wants = sources;
          after = sources;
          serviceConfig.LoadCredential = lib.mapAttrsToList (credential: source: "${credential}:${source}") credentials;
        }) vmCredentials;
      };
    };
}
