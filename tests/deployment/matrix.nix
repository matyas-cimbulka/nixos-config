{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring sameMembers withKey;
  matrix = guest "matrix";
  containers = matrix.virtualisation.oci-containers.containers;
  enrolledMatrix = (withKey "matrix").guest "matrix";
  readMount = container: target: let
    suffix = ":${target}:ro";
    mount = lib.findFirst (lib.hasSuffix suffix) (throw "Missing read-only mount at ${target}.") containers.${container}.volumes;
  in builtins.fromJSON (builtins.readFile (lib.removeSuffix suffix mount));
  synapseSettings = readMount "synapse" "/etc/synapse/homeserver.yaml";
in
{
  flake.lib.deploymentTests.matrix = {
    element-web-serves-client-discovery = check "Element must serve its settings and Matrix client discovery for the same homeserver."
      (let
        element = containers.element-web;
        discovery = readMount "element-web" "/app/.well-known/matrix/client";
        settings = readMount "element-web" "/app/config.json";
      in element.ports == [ "8090:80" ]
        && discovery == { "m.homeserver".base_url = "https://matrix.cimbulka.net"; }
        && settings.default_server_config."m.homeserver" == discovery."m.homeserver"
        && settings.disable_custom_urls);
    synapse-has-private-database = check "Synapse must publish only its client listener and reach PostgreSQL on a dedicated private network."
      (containers ? synapse && containers ? matrix-postgres && (let
        synapse = containers.synapse;
        database = containers.matrix-postgres;
        settings = synapseSettings;
      in synapse.ports == [ "8008:8008" ] && database.ports == [ ]
        && sameMembers synapse.networks [ "proxy" "matrix-db" ] && database.networks == [ "matrix-db" ]
        && lib.hasInfix "--internal" matrix.systemd.services.matrix-db-network.script
        && settings.server_name == "cimbulka.net"
        && settings.public_baseurl == "https://matrix.cimbulka.net/"
        && settings.listeners == [{ port = 8008; type = "http"; tls = false; x_forwarded = true; resources = [{ names = [ "client" ]; }]; }]
        && settings.federation_domain_whitelist == [ ] && settings.trusted_key_servers == [ ]
        && !settings.enable_registration && !settings.allow_guest_access && !settings.password_config.enabled
        && settings.database.name == "psycopg2" && settings.database.args.host == "matrix-postgres"
        && settings.database.args.user == "synapse" && !(settings.database.args ? password)
        && builtins.elem "/run/matrix-db/pgpass:${settings.database.args.passfile}:ro" synapse.volumes
        && builtins.elem "/var/lib/matrix-synapse:/data" synapse.volumes
        && builtins.elem "/var/lib/matrix-postgres-mas/data:/var/lib/postgresql/data" database.volumes
        && lib.all (path: lib.any (volume: volume.mountPoint == path) matrix.microvm.volumes)
          [ "/var/lib/matrix-synapse" "/var/lib/matrix-postgres-mas" ]));
    mas-handles-matrix-authentication = check "Synapse must delegate login to MAS and support QR rendezvous."
      (let
        synapse = containers.synapse;
        settings = synapseSettings;
      in (settings.matrix_authentication_service.enabled or false)
        && !(settings ? oidc_providers)
        && settings.matrix_authentication_service.endpoint == "http://mas:8080"
        && settings.experimental_features.msc4108_enabled
        && builtins.elem "/run/matrix-authentication/synapse-secret:${settings.matrix_authentication_service.secret_path}:ro" synapse.volumes
        && credentialWiring {
          vm = "matrix"; service = containers.mas.serviceName; name = "synapse-oidc-client-secret";
          source = host.sops.secrets.synapse-oidc-client-secret.path;
          consumedPaths = lib.splitString " " matrix.systemd.services.${containers.mas.serviceName}.preStart;
        });
    mas-has-private-database = check "MAS and its dedicated database must start, and only MAS may publish a port."
      (containers ? mas && containers ? mas-postgres
        && containers.mas.autoStart && containers.mas-postgres.autoStart
        && containers.mas.ports == [ "8080:8080" ] && containers.mas-postgres.ports == [ ]
        && containers.mas.networks == [ "proxy" "mas-db" ] && containers.mas-postgres.networks == [ "mas-db" ]
        && builtins.elem "mas-postgres" containers.mas.dependsOn
        && lib.hasInfix "--internal" matrix.systemd.services.mas-db-network.script
        && lib.any (volume: volume.mountPoint == "/var/lib/matrix-authentication") matrix.microvm.volumes);
    mas-trusts-ingress = check "MAS must take client addresses from ingress, or its rate limits treat every visitor as one."
      (let
        script = matrix.systemd.services.mas-state.script;
        settings = builtins.fromJSON (builtins.readFile (lib.findFirst (lib.hasSuffix "-mas-base.yaml")
          (throw "Missing MAS settings.") (lib.splitString " " script)));
      in (settings.http.trusted_proxies or [ ]) == [ deploymentHelpers.bridgeSubnet ]);
    hookshot-registration-is-private = check "Hookshot must share its runtime registration with Synapse without publishing its appservice listener."
      (containers ? hookshot && (let
        hookshot = containers.hookshot;
        synapse = containers.synapse;
        settings = synapseSettings;
      in hookshot.ports == lib.optional matrix.services.teleport.enable "127.0.0.1:9900:9000"
        && builtins.elem "proxy" hookshot.networks && builtins.elem "synapse" hookshot.dependsOn
        && settings.app_service_config_files == [ "/etc/synapse/appservice-0.json" ]
        && builtins.elem "/run/hookshot/registration.json:/etc/synapse/appservice-0.json:ro" synapse.volumes
        && builtins.elem "hookshot-state.service" matrix.systemd.services.${synapse.serviceName}.requires
        && lib.any (volume: volume.mountPoint == "/var/lib/matrix-hookshot") matrix.microvm.volumes));
    hookshot-teleport-origin-is-loopback-only = check "Only an enrolled Matrix agent may publish the Hookshot webhook listener as a Teleport app."
      (let
        app = enrolledMatrix.services.teleport.settings.app_service or {};
        hookshot = enrolledMatrix.virtualisation.oci-containers.containers.hookshot;
      in (app.enabled or false)
        && lib.any (entry: entry.name == "hookshot-webhook" && entry.uri == "http://127.0.0.1:9900"
          && entry.labels.access == "hookshot-webhook") app.apps
        && hookshot.ports == [ "127.0.0.1:9900:9000" ]);
  };
}
