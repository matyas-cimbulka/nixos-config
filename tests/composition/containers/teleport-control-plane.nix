{ config, lib, compositionHelpers, ... }:
let
  inherit (compositionHelpers) mkSystem check;
  modules = config.flake.modules.nixos;
  system = mkSystem [ modules.docker modules.teleport-control-plane ] {
    deployment.teleport-control-plane = {
      domain = "teleport.cimbulka.net";
      dataVolume = "/var/lib/test-teleport";
      originTls = { certificateFile = "/run/test-secrets/cert.pem"; keyFile = "/run/test-secrets/key.pem"; };
    };
  };
  container = system.config.virtualisation.oci-containers.containers.teleport-control-plane;
  settings = builtins.fromJSON (builtins.readFile (lib.removeSuffix ":/etc/teleport/teleport.yaml:ro"
    (lib.findFirst (lib.hasSuffix ":/etc/teleport/teleport.yaml:ro") (throw "Teleport must mount its configuration read-only.") container.volumes)));
  unit = system.config.systemd.services.docker-teleport-control-plane;
in
{
  flake.lib.compositionTests.teleport-control-plane = {
    control-plane-only = check "Teleport should run only Auth and Proxy, persist state, and publish no host ports."
      (settings.auth_service.enabled && settings.proxy_service.enabled && !settings.ssh_service.enabled
        && settings.auth_service.proxy_listener_mode == "multiplex"
        && builtins.elem "/var/lib/test-teleport:/var/lib/teleport" container.volumes
        && container.ports == []);
    waits-for-state-and-serves-origin-certificate = check "Teleport should wait for its state mount and present the supplied origin certificate."
      (unit.unitConfig.RequiresMountsFor == [ "/var/lib/test-teleport" ]
        && settings.proxy_service.https_keypairs == [{ cert_file = "/etc/teleport/origin/cert.pem"; key_file = "/etc/teleport/origin/key.pem"; }]
        && builtins.elem "/run/teleport-origin-tls:/etc/teleport/origin:ro" container.volumes
        && lib.hasInfix "/run/test-secrets/cert.pem /run/teleport-origin-tls/cert.pem" unit.preStart
        && lib.hasInfix "/run/test-secrets/key.pem /run/teleport-origin-tls/key.pem" unit.preStart);
    passwordless-webauthn-by-default = check "Teleport should default to passwordless WebAuthn at its public hostname."
      (let auth = settings.auth_service.authentication; in
        settings.proxy_service.public_addr == "teleport.cimbulka.net:443"
        && auth.type == "local" && auth.passwordless && auth.connector_name == "passwordless"
        && auth.second_factors == [ "webauthn" ] && auth.webauthn.rp_id == "teleport.cimbulka.net");
  };
}
