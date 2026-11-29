{ inputs, ... }:
let pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux; in {
  flake.packages.x86_64-linux = {
    opensandbox-dev = pkgs.callPackage ./opensandbox-dev.pkgs.nix {};
    opensandbox-cli = pkgs.callPackage ./opensandbox-cli.pkgs.nix {};
  };
}
