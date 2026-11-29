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
      extraPackages = with pkgs; [ dockerTools.binSh jujutsu openssh ncurses tuios pi-coding-agent ];
    };
    opensandbox-cli = pkgs.callPackage ./opensandbox-cli.pkgs.nix {};
  };
}
