# Go-live of the new layout

Last checked: 2026-12-22

The new layout goes live with the reinstall in brief 4 of the
[cleanup roadmap](cleanup-roadmap.md). Input for briefs 3 and 4. Delete this note when the
reinstall is done.

## Where the data moves

For brief 3. Volumes are images in `/var/lib/microvms/<vm>/`, so every renamed VM starts empty.

| Old image, or Docker volume | New image | Mounted at |
| --- | --- | --- |
| `behemoth/behemoth-docker.img`, volume `pocket-id-data` | `identity/identity-pocket-id.img` | `/var/lib/pocket-id` |
| `behemoth/behemoth-docker.img`, volume `teleport-data` | `access/access-teleport-control-plane.img` | `/var/lib/teleport-control-plane` |
| `behemoth/behemoth-docker.img`, volume `traefik-acme` | `ingress/ingress-traefik-acme.img` | `/var/lib/traefik-acme` |
| `behemoth/behemoth-matrix-synapse.img` | `matrix/matrix-synapse.img` | `/var/lib/matrix-synapse` |
| `behemoth/behemoth-matrix-postgres-mas.img` | `matrix/matrix-postgres-mas.img` | `/var/lib/matrix-postgres-mas` |
| `behemoth/behemoth-hookshot.img` | `matrix/matrix-hookshot.img` | `/var/lib/matrix-hookshot` |
| `behemoth/behemoth-mas.img` | `matrix/matrix-mas.img` | `/var/lib/matrix-authentication` |
| `behemoth/behemoth-ai-gateway.img` | `ai/ai-gateway.img` | `/var/lib/ai-gateway` |
| `thoth/thoth-grafana.img` | `monitoring/monitoring-grafana.img` | `/var/lib/grafana` |
| `thoth/thoth-prometheus.img` | `monitoring/monitoring-prometheus.img` | `/var/lib/prometheus2` |
| `thoth/thoth-loki.img` | `monitoring/monitoring-loki.img` | `/var/lib/loki` |
| `thoth/thoth-tempo.img` | `monitoring/monitoring-tempo.img` | `/var/lib/tempo` |

- The Docker volumes are in `volumes/<name>/_data` inside `behemoth-docker.img`. The rest of
  that image is container images and layers, which are downloaded again.
- `behemoth/behemoth-matrix-postgres.img` is the unused database from before MAS. The new
  layout has no place for it.
- Start fresh instead of moving: each VM's `ssh-host-keys.img`, `*-tailscale.img` and
  `*-teleport-node.img`, `thoth-grafana-hookshot-tbot.img`, and everything of Donnager's.

## Changes outside this repository

For brief 4.

- **Cloudflare Tunnel:** change the origin of each public hostname from
  `https://behemoth.internal.cimbulka.net:443` to
  `https://ingress.jupiter.internal.cimbulka.net:443`. The connector moves to `ingress` with
  the same token.
- **Tailscale:** remove `tycho`, `anderson`, `behemoth` and `donnager`. In the policy, replace
  Behemoth with `ingress`. In the DNS settings, replace Anderson's address with that of `dns`.
  Put the new address of `ingress` in `modules/microvms/dns.nix`, as in
  [Manual steps](../guides/manual-steps.md#1-point-tailscale-at-the-new-machines).
- **1Password:** rename the `tycho` entry in **Homelab AGE keys** to `jupiter`, and change the
  path in the [deploy guide](../guides/deploy-server.md#install-from-scratch).
- **Teleport:** if its state is restored, remove the old nodes and the tokens `tycho-node`,
  `anderson-node`, `behemoth-node`, `donnager-node` and `thoth-node`.
- **Secrets file**, by the user: add keys for `identity`, `access`, `matrix` and `ai`, and their
  public halves in `modules/hosts/jupiter/default.nix`. Without the last two, Matrix alerts and
  the AI gateway don't work through Teleport. `donnager-teleport-enrollment-key` is unused. The
  other four keys can be renamed together with `keyOwners` in `microvms.nix`.
- **Grafana:** dashboards and alerts that filter on the old machine names need the new ones.
