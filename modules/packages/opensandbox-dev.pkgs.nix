{ lib, dockerTools, buildEnv, bashInteractive, coreutils, gnused, gawk, gnugrep, gitMinimal, ripgrep, cacert, ncurses
, imageName ? "donnager/dev-shell", extraPackages ? [], user ? null
}:
let
  home = if user == null then "/root" else "/home/${user}";
  nss = if user == null then dockerTools.fakeNss else dockerTools.fakeNss.override {
    extraPasswdLines = [ "${user}:x:1000:1000:Development user:${home}:/bin/bash" ];
    extraGroupLines = [ "${user}:x:1000:" ];
  };
  imageConfig = {
    WorkingDir = "/workspace";
    Env = [
      "PATH=/bin"
      "HOME=${home}"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
      "TERM=xterm-256color"
      "TERMINFO_DIRS=/share/terminfo"
    ];
    Cmd = [ "/bin/sleep" "infinity" ];
  } // lib.optionalAttrs (user != null) { User = "1000:1000"; };
in
dockerTools.buildLayeredImage {
  name = imageName;
  contents = [ (buildEnv {
    name = "dev-shell-tools";
    paths = [ bashInteractive coreutils gnused gawk gnugrep gitMinimal ripgrep cacert ncurses dockerTools.usrBinEnv nss ] ++ extraPackages;
    pathsToLink = [ "/bin" "/usr" "/etc" "/share/terminfo" ];
  }) ];
  extraCommands = ''
    mkdir -p tmp .${home} workspace opt/opensandbox
    chmod 1777 tmp
  '';
  fakeRootCommands = lib.optionalString (user != null) ''
    chown 1000:1000 .${home} workspace
  '';
  config = imageConfig;
  passthru = { inherit imageConfig; };
}
