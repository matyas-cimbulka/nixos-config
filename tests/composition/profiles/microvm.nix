{ inputs, config, lib, compositionHelpers, ... }:
let
  inherit (compositionHelpers) mkSystem check ports;
  modules = config.flake.modules.nixos;
  fixture = profile: mkSystem [ inputs.microvm.nixosModules.microvm profile ] {
    networking.hostName = "test";
    deployment = {
      alloy.overrideLokiIntegration = true;
      teleport-node.proxyServer = "teleport.example.invalid:443";
      teleport-enrollment = { tokenName = "test-node"; privateKeyFile = "/run/test-key"; };
    };
  };
  plain = fixture modules.microvm-profile;
  docker = fixture modules.microvm-docker-profile;
  image = configuration: mountPoint: (lib.findFirst (volume: volume.mountPoint == mountPoint) { image = null; }
    configuration.config.microvm.volumes).image;
in
{
  flake.lib.compositionTests.microvm-profile = {
    names-volumes-after-the-vm = check "The VM profiles should name the Teleport and Docker volumes after the VM."
      (image plain "/var/lib/teleport" == "test-teleport-node.img" && image docker "/var/lib/docker" == "test-docker.img");
    docker-is-opt-in = check "Only the Docker VM profile should run Docker and expose cAdvisor."
      (!plain.config.virtualisation.docker.enable && image plain "/var/lib/docker" == null && ports plain "lan0" == [ 12345 ]
        && docker.config.virtualisation.docker.enable && builtins.elem 8081 (ports docker "lan0"));
  };
}
