# Go-live of the new layout

Last checked: 2026-12-22

The new layout goes live with the reinstall in brief 4 of the
[cleanup roadmap](cleanup-roadmap.md). Input for brief 4. Delete this note when the
reinstall is done.

## Old data

**User decision (2026-12-22):** nothing moves. The reinstall deletes all data on the old server,
because it holds nothing the user wants to keep, and every VM starts empty.

## Changes outside this repository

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
- **Secrets file**, by the user: add keys for `identity`, `access`, `matrix` and `ai`, and their
  public halves in `modules/hosts/jupiter/default.nix`. Without the last two, Matrix alerts and
  the AI gateway don't work through Teleport. `donnager-teleport-enrollment-key` is unused. The
  other four keys can be renamed together with `keyOwners` in `microvms.nix`.
