# Brief: New layout

2026-12-22 · Source: `docs/agents/cleanup-roadmap.md`, section 2 and security findings 1 and 2

> **A brief, not a plan.** Implementer, change it like this:
> - **Sketch:** change it freely.
> - **Open questions:** answer them from the code or by testing, and log the answer under Changes.
> - **Decisions, Rejected:** if a reason no longer holds or new evidence turns up, stop. Tell the user what you found and what you propose, and wait for their OK.
> - **Intent, Constraints:** change them only when the user asks or agrees.
> - After an approved change, edit the section in place and log it under Changes.

## Intent
Split the services so a small update to one doesn't take down the others, keep connectivity separate from applications, give machines names that say what they are, and stop VMs from reaching or impersonating each other.

Done when: `new-layout` builds `jupiter` with the seven VMs below, all test suites pass, and one packaged command, ready for the go-live, proves from inside a VM that unlisted ports, another VM's address and another VM's name can't be used.

Built as 2 PRs from this brief:
1. **Names and split.** Jupiter and seven role-named VMs, still on the bridge. Builds on `new-layout`, created from `docs/guides-and-agent-notes`. Done when: everything builds, and changing one application VM's config changes no other VM's system.
2. **Routed network.** Static addresses, DNS records and allow rules. Builds on part 1. Done when: the bridge and DHCP are gone, tests cover every allowed connection, and the packaged check exists.

The VMs: `dns` (Blocky), `ingress` (Traefik, Cloudflare Tunnel), `identity` (Pocket ID), `access` (Teleport control plane), `matrix` (Synapse, MAS, Hookshot, Element), `ai` (AI gateway), `monitoring` (Prometheus, Loki, Tempo, Grafana).

## Constraints
- Nothing is deployed from this brief. It goes live with the reinstall in brief 4. `main` stays deployable to the live server, and its fixes are carried into `new-layout`.
- Volumes live in `/var/lib/microvms/<vm>/`, so a renamed VM starts empty. That is fine, because no old data is kept.
- List every change outside the repo for brief 4: Cloudflare Tunnel origin, Tailscale names and policy, 1Password entry, and old Teleport nodes and tokens.
- Editing secrets needs the user's explicit request. New VMs need Teleport keys. Until those exist, the config must still build with those agents off.
- Public site names, OIDC client IDs and callback URLs, the Matrix server name and the Teleport cluster name don't change.
- The composition model stays, apart from the exception below. Update `AGENTS.md`, notes, guides and `tests/README.md` in the same PR that makes them wrong.

## Decisions
- Go live with the reinstall, because there are no backups and moving live data would need throwaway migration code.
- Keep the work off `main` until then, because the live server may still need fixes. The user accepts the rebasing.
- Seven VMs, because microvm.nix restarts only VMs whose own config changed. `dns` is apart from `ingress` so route changes don't interrupt DNS, and `identity` is apart from `access` so a Pocket ID update doesn't cut Teleport sessions.
- Remove Donnager and its nested virtualisation, because it is empty and sandbox work starts from fresh requirements.
- VMs are named by role. Hardware is named after solar system objects: inner system for personal devices, outer for remote servers, with distance and size hinting at the machine's. Tycho becomes `jupiter`. This replaces the *Expanse* rule, because names should be easy to infer.
- Internal names are `<role>.<hardware>.internal.cimbulka.net`. Teleport nodes register as `<role>.<hardware>`, because Teleport matches registered names, not DNS, so SSH needs no extra records.
- Routed links without a bridge. Jupiter forwards only listed connections and drops wrong source addresses, because this fixes security findings 1 and 2.
- One table of VM names and addresses, a narrow exception to the no-inventory rule: names and addresses only, no services or discovery. Jupiter uses it for routes, rules and fixed dnsmasq records, because hosts files would restart every VM on each change and containers don't inherit them.
- Only `jupiter`, `dns` and `ingress` join Tailscale, because tailnet devices connect to them directly. If Teleport is down, SSH to a VM by jumping through Jupiter.
- Two PRs into `new-layout`, because moving services and new networking are easier to check apart.
- Plain HTTP between VMs stays, because traffic crosses only Jupiter and no VM can fake its address.
- Pocket ID, Teleport and Traefik's certificates get their own volumes instead of sitting inside Docker's image, so brief 3 can back them up without the container images.
- A Traefik route change may restart `ingress` and briefly drop all sites, because avoiding it needs extra machinery.

## Rejected
- Five VMs, because each new route would restart DNS. One VM per service, because it splits parts that are useless alone.
- Consul with transparent proxies, because it adds an agent per VM, a proxy per service and a central server, and its VM docs don't cover Docker. Reconsider when a second server is planned. Until then, a second server can get its own address range and a tunnel.
- Static addresses on the current bridge, because both security findings would stay open.

## Open questions
- How much RAM does each VM need? Estimate about 20 GiB in total; the live server's Prometheus data answers it.
- Do dotted node names work with `tsh ssh` and with `ssh` through `tsh config`? A test node answers it.
- Which connections must be allowed? Collect them from the modules: scrapes, logs, traces, proxy targets, OIDC through `ingress`, Teleport agents, and Jupiter's own DNS and metrics ports.
- How does Traefik trust Teleport's origin certificate once they are on different VMs? Today both read it from one local directory. Try generating it on Jupiter and passing it to both VMs.
- Can a NixOS VM test cover the allow rules and spoofing before the go-live? Try it on a Linux builder with KVM.

## Sketch
Follow microvm.nix's `doc/src/routed-network.md`, plus forward filtering and a source check per TAP. Links that only work on one Docker network today need explicit wiring: Traefik's labels, Pocket ID's network alias, the AI gateway's Teleport app and Hookshot's webhook app. Keep each allow rule next to the wiring that needs it where the composition rules permit.

## Changes
- 2026-12-22: `new-layout` starts from `docs/guides-and-agent-notes` instead of `main`, because the guides and notes that part 1 updates exist only there. The user agreed.
- 2026-12-22: Part 1 built on `feat/jupiter-role-vms`, from `new-layout` at `e303854c82610bcd1809be01ae1d9436cb64458f`.
- 2026-12-22: The user approved these for part 1: the automatic Traefik labels and Traefik's Docker socket access are removed, because no application shares a VM with Traefik; the agents on `ai` and `matrix` serve the AI gateway and Hookshot apps, so `access` connects to neither; `jupiter`, `dns`, `ingress` and `monitoring` keep the Teleport keys of Tycho, Anderson, Behemoth and Thoth.
- 2026-12-22: Answered: Jupiter creates Teleport's origin certificate once and passes it to `access` and `ingress`, because both must hold the same one. Only `access` gets the key. Not yet tested at runtime.
- 2026-12-22: Still open: RAM per VM. Part 1 uses estimates that add up to 19 GiB, because the live server's Prometheus wasn't available.
- 2026-12-22: Still open: dotted node names with `tsh ssh` and `ssh`. Agents register as `<role>.jupiter`, and a live test node has to confirm it.
- 2026-12-22: VMs `want` Jupiter's DNS and secrets units instead of requiring them, because `requires` would restart every VM when a secret or DNS setting changes.
- 2026-12-22: Part 1's "done when" is only partly shown. Nothing was built, because that needs a Linux builder, and the user chose to finish both parts before using the live server. Updating any one VM changes no other VM's system, but turning the AI gateway, Grafana MCP or an agent on or off also changes `access`, which holds their Teleport roles and tokens. The user accepted that on 2026-12-22, because they rarely switch those.
- 2026-12-22: Docker VMs wait for the network and use `10.88.0.0/24` for the `proxy` network. The review found that containers could start before DHCP, and that another Docker network could take the old range on an empty volume.
- 2026-12-22: The list of old to new volume locations is removed, because the user decided in [the backups brief](backups.md) that nothing from the old server is kept.
