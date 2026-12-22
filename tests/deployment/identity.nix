{ deploymentHelpers, lib, ... }:
let
  inherit (deploymentHelpers) host guest check credentialWiring sameMembers bridgeSubnet tracesReachTempo;
  identity = guest "identity";
  pocketId = identity.virtualisation.oci-containers.containers.pocket-id;
  metricsPort = toString identity.deployment.pocket-id.metricsPort;
in
{
  flake.lib.deploymentTests.identity = {
    pocket-id-credential-wiring = credentialWiring {
      vm = "identity"; service = pocketId.serviceName; name = "pocket-id.env";
      source = host.sops.templates."pocket-id.env".path;
      consumedPaths = pocketId.environmentFiles;
    };
    environment-template-uses-intended-secrets = check "Pocket ID's environment template must reference its SOPS secrets."
      (let template = host.sops.templates."pocket-id.env"; in
        lib.hasInfix "ENCRYPTION_KEY=${host.sops.placeholder.pocket-id-encryption-key}" template.content
        && lib.hasInfix "SMTP_PASSWORD=${host.sops.placeholder.pocket-id-smtp-password}" template.content
        && template.mode == "0400");
    data-has-its-own-volume = check "Pocket ID's database must persist outside Docker's image store."
      (builtins.elem "/var/lib/pocket-id:/app/data" pocketId.volumes
        && lib.any (volume: volume.mountPoint == "/var/lib/pocket-id") identity.microvm.volumes);
    publishes-only-app-and-metrics = check "Pocket ID must publish only its application and metrics ports."
      (sameMembers pocketId.ports [ "1411:1411" "${metricsPort}:${metricsPort}" ]);
    trusts-only-the-vm-network = check "Pocket ID must accept proxy headers only from the VM network, where ingress has no fixed address yet."
      (pocketId.environment.TRUST_PROXY == bridgeSubnet);
    metrics-remain-enabled = check "Pocket ID must keep its Prometheus metrics."
      (pocketId.environment.OTEL_METRICS_EXPORTER == "prometheus");
    traces-reach-tempo = tracesReachTempo identity pocketId.environment.OTEL_EXPORTER_OTLP_TRACES_ENDPOINT;
  };
}
