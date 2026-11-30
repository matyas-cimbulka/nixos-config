{ inputs, ... }:
let
  pkgs = inputs.nixpkgs.legacyPackages.x86_64-linux;
  devImage = pkgs.callPackage ./opensandbox-dev.pkgs.nix {};
in {
  flake.packages.x86_64-linux = {
    opensandbox-dev = devImage;
    opensandbox-personal = devImage.override {
      imageName = "donnager/dev-personal";
      user = "matyas";
      extraPackages = with pkgs; [ dockerTools.binSh jujutsu openssh tuios pi-coding-agent teleport ];
    };
    opensandbox-cli = pkgs.callPackage ./opensandbox-cli.pkgs.nix {};
  };
}
