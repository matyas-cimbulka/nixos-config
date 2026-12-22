{
  # Certificate for Traefik's connection to Teleport. The two run on different VMs, so
  # Jupiter creates it once: `access` gets both halves, `ingress` only the certificate.
  flake.modules.nixos.jupiter-teleport-origin-tls = { config, lib, pkgs, ... }:
    let
      inherit (config.microvm.vms.access.config.config.deployment.teleport-control-plane) domain;
    in
    {
      systemd.services.teleport-origin-tls = {
        description = "Create the Teleport origin certificate";
        path = [ pkgs.openssl ];
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          StateDirectory = "teleport-origin-tls";
          StateDirectoryMode = "0700";
          UMask = "0077";
        };
        # The certificate is moved last, so an interrupted run starts over.
        script = ''
          cd "$STATE_DIRECTORY"
          if [ ! -s cert.pem ]; then
            openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes \
              -days 3650 -subj ${lib.escapeShellArg "/CN=${domain}"} \
              -addext ${lib.escapeShellArg "subjectAltName=DNS:${domain}"} \
              -addext basicConstraints=critical,CA:FALSE -addext extendedKeyUsage=serverAuth \
              -keyout key.tmp -out cert.tmp
            mv key.tmp key.pem
            mv cert.tmp cert.pem
          fi
        '';
      };
    };
}
