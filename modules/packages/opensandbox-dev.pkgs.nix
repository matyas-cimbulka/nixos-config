{ dockerTools, buildEnv, bashInteractive, coreutils, gnused, gawk, gnugrep, gitMinimal, ripgrep, cacert }:
dockerTools.buildLayeredImage {
  name = "donnager/dev-shell";
  contents = [ (buildEnv {
    name = "dev-shell-tools";
    paths = [ bashInteractive coreutils gnused gawk gnugrep gitMinimal ripgrep cacert dockerTools.usrBinEnv dockerTools.fakeNss ];
    pathsToLink = [ "/bin" "/usr" "/etc" ];
  }) ];
  extraCommands = ''
    mkdir -p tmp root workspace opt/opensandbox
    chmod 1777 tmp
  '';
  config = {
    WorkingDir = "/workspace";
    Env = [ "PATH=/bin" "HOME=/root" "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt" ];
    Cmd = [ "/bin/sleep" "infinity" ];
  };
}
