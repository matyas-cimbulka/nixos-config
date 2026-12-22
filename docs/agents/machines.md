# Machines and VMs

Last checked: 2026-12-22

**User decision (2026-12-22):** names say what a machine is, because the old names from
*The Expanse* couldn't be inferred. VMs are named by role. Hardware is named after solar
system objects: inner system for personal devices, outer for remote servers, with distance
and size hinting at the machine's.

`jupiter` is the only server: an i7-7700 (4 cores, 8 threads), 64 GiB RAM and two 4 TB HDDs. Until the reinstall, the live server still runs the old layout
from `main`; see [Go-live of the new layout](layout-go-live.md).

| VM | Runs |
| --- | --- |
| `dns` | Blocky, DNS for tailnet devices |
| `ingress` | Traefik, Cloudflare Tunnel |
| `identity` | Pocket ID |
| `access` | Teleport control plane |
| `matrix` | Synapse, MAS, Hookshot, Element Web |
| `ai` | LiteLLM and the Claude bridge |
| `monitoring` | Prometheus, Loki, Tempo, Grafana |

- **User decision (2026-12-22):** seven VMs, because microvm.nix restarts a VM only when its
  own system changes. `dns` is apart from `ingress` so route changes don't interrupt DNS, and
  `identity` is apart from `access` so a Pocket ID update doesn't cut Teleport sessions. A
  nixpkgs update can still restart every VM.
- **User decision (2026-12-22):** turning the AI gateway, Grafana MCP or a Teleport agent on or
  off may also change `access`, which holds their Teleport roles and tokens. It happens rarely.
- VMs only `want` Jupiter's DNS and secrets units, because with `requires` a restart of either
  would restart every VM. So a VM doesn't restart when a secret changes, and keeps the old
  value until someone restarts it.
- **User decision (2026-12-22):** only `jupiter`, `dns` and `ingress` join Tailscale, because
  tailnet devices connect to them directly.
- Internal names are `<role>.jupiter.internal.cimbulka.net`. They work on Jupiter and its VMs,
  not in the tailnet. Without Teleport, use
  `ssh -J matyas@jupiter matyas@<role>.jupiter.internal.cimbulka.net`.
- Every route to an application is in `modules/microvms/ingress.nix`, and the application's
  VM publishes the matching port. Traefik has no access to a Docker socket.
- Those published ports are open to every VM on the bridge, and Pocket ID and MAS trust proxy headers
  from the whole VM network. Both hold only until part 2 of [the brief](briefs/new-layout.md)
  adds fixed addresses and allow rules. Until then a VM can also reach
  Synapse paths that the `ingress` routes leave out, such as `/_synapse/admin`.
- The Docker `proxy` network uses `10.88.0.0/24`. Docker picks its other networks from
  `172.17`–`172.31` and `192.168`, so a fixed range there could already be taken on first boot.
- Memory sizes are estimates, 19 GiB in total. Compare them with real usage.
