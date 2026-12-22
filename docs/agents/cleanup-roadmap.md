# Config cleanup roadmap

Last checked: 2026-12-22

Started 2026-12-22. Input for four `/workflows:plan-feature` sessions, run in
this order, one session per brief. Delete this file when brief 4 is done.

This is not a brief. "Asked for" is the user's request. "Findings" are facts
checked on 2026-12-22. "Ask" lists what only the user can settle. Suggestions
are marked as such; nothing beyond "Settled" has been agreed.

## Settled

- Four briefs, in this order: docs and `AGENTS.md`, new layout, backups, encryption.
- Briefs are saved in the agent docs in this repo, not in Notion. This overrides
  the `plan-feature` skill. Suggested path: `docs/agents/briefs/`.
- Keep the current composition model ([note](module-composition.md)) as it is.

## State of the repo

- `nix flake update` was run on 2026-12-22. Before and after it, all 233
  composition and 90 deployment tests passed and the Tycho host evaluated.
  Nothing was built or deployed.
- Check on the first deploy: `mcp-grafana` 1.2.0 to 2.8.0 (Teleport's allowlist
  in `modules/hosts/tycho/microvms.nix` matches its tool names), Alloy 1.17.1 to
  1.22.1, Blocky 0.35.0 to 0.38.0.
- `main` retired OpenSandbox. `feat/opensandbox` is unmerged and will never be built;
  see [Agent sandboxes](agent-sandboxes.md).

## 1. Docs and AGENTS.md

Built from [its brief](briefs/docs-and-agents-md.md) on 2026-12-22. Lasting decisions
are in `AGENTS.md` and the notes next to this file.

## 2. New layout

Planned in [its brief](briefs/new-layout.md) on 2026-12-22, which settles the questions
below. It is built on the `new-layout` branch and goes live with the reinstall in brief 4.

**Asked for**
- Role-based names for machines and VMs, easy to remember and infer.
- More VMs, so a small update to one service doesn't take down more than half of
  them. Services that provide networking and connections must be separate, with
  limited downtime.
- Simpler internal networking: a unique static IP per VM, loaded into the other
  VMs' hosts files. Look up and recommend the best approach.

**Findings**
- Host: i7-7700 (4 cores, 8 threads), 64 GiB RAM, two 4 TB HDDs. Guests reserve
  11 vCPU and 28.5 GiB.
- Behemoth runs Traefik, Pocket ID, the Teleport control plane, Synapse, MAS,
  Hookshot, Element and the AI gateway. Anderson runs tailnet DNS and the
  Cloudflare Tunnel. Thoth runs monitoring. Donnager is empty since OpenSandbox left.
- microvm.nix restarts a guest when that guest's system changes. A split isolates
  single-service updates; a nixpkgs update can still restart every VM.
- Traefik finds services through the local Docker socket and proxy network.
  Services moved to another VM need explicit routes.
- dnsmasq on Tycho does DHCP and names, forwards other DNS queries, and maps
  `id.`, `grafana.` and `teleport.cimbulka.net` to Behemoth. Traefik's container
  uses it directly (`--dns=10.77.0.1`).
- `module-composition.md` says not to introduce a shared deployment
  inventory. A name-to-IP table loaded into every VM conflicts with that.
- microvm.nix documents static guest addresses in `doc/src/routed-network.md`.
- [Security findings](#security-findings-for-briefs-2-to-4) 1 and 2 (flat bridge, no
  anti-spoofing) concern this same network.
- State outside the repo that a rename touches: the Cloudflare Tunnel origin
  `behemoth.internal.cimbulka.net`, Tailscale device names, and Teleport nodes
  and tokens. Inside it: the tailnet IP in `modules/microvms/anderson.nix`, SOPS
  key names, volume image names, and most deployment tests.

**Ask**
- Is this deployed to the current server before backups exist? Splitting
  Behemoth means moving live data. Suggestion: build and test it in the repo and
  deploy it with the reinstall, or take a one-off copy of the volumes first.
- Which services count as connectivity?
- Allow a narrow exception to the no-inventory rule for the address table?
- `AGENTS.md` prescribes names from *The Expanse*. Are they dropped everywhere,
  including workstations?

**Check in code or by testing**
- Whether Docker containers can resolve names that exist only in the guest's
  hosts file. If not, static dnsmasq records may be the better option.

## 3. Backups

**Asked for**
- Back up the VM volumes to a Hetzner Storage Box, partly to make the reinstall
  easier. Recommend the best way to store the volumes on the host's disk.

**Findings**
- Volumes are raw images, by default ext4 inside, on the btrfs subvolume
  `@microvms`, mounted with `compress=zstd:6`.
- Borg's docs recommend a filesystem snapshot on the VM host for live VMs. It
  gives crash consistency for the images, not for files inside them.
- Synapse, MAS and the AI gateway each have their own PostgreSQL.
- Several secrets are generated on first boot and exist only on guest volumes
  ([security finding 8](#security-findings-for-briefs-2-to-4)).
- [Storage Box access](https://docs.hetzner.com/storage/storage-box/access/access-ssh-rsync-borg):
  port 23 supports Borg (1.1, 1.2 and 1.4; choose with `--remote-path`), restic
  over SFTP, rsync and rclone. Borg append-only mode works, but a restricted
  client can still mark archives as deleted until an unrestricted client writes.
- [Storage Box limits](https://docs.hetzner.com/storage/storage-box/general):
  sub-accounts see only their own directory, and there are 10 connections per
  account. The pages read don't say whether an SSH client can delete snapshots.

**Ask**
- How much data loss is acceptable, how long to keep backups, and which data may
  be left out (metrics and logs, for example)?
- Where is the backup encryption key kept, so a restore works without the server?

**Must hold (suggestion):** a restore is tested before brief 4 wipes the disks.

## 4. Encryption

**Asked for**
- Full disk encryption that survives unattended reboots of a remote server, with
  no passphrase typed in.
- A reinstall and redeploy that is prepared in advance and done in pieces.

**Findings**
- Both disks are plain btrfs RAID1
  ([security finding 3](#security-findings-for-briefs-2-to-4)). GRUB boots in legacy BIOS mode with `/boot`
  inside btrfs, so `/boot` needs a new place.
- `facter.json` lists no TPM and no UEFI. Hetzner's
  [UEFI page](https://docs.hetzner.com/robot/dedicated-server/operating-systems/uefi/)
  doesn't guarantee UEFI for models from before 2021 and doesn't mention TPM.
- NixOS has `boot.initrd.clevis`, which unlocks LUKS with TPM2, a Tang key server,
  or a combination, and falls back to interactive unlock. Tang needs networking
  in the initrd and a second machine.
- SSH in the initrd is the usual manual fallback:
  [NixOS wiki](https://wiki.nixos.org/wiki/Remote_disk_unlocking).
- Tycho's SOPS age key is at `/var/lib/sops-nix/key.txt` and must be restored or
  replaced during a reinstall.

**Ask**
- What is the threat: a swapped or discarded disk, or someone with access to the
  running server?
- Is there a second always-on machine that could run Tang, and where?
- How long may services be down during the reinstall?

**Check on the server:** `ls /sys/class/tpm`.

## Security findings for briefs 2 to 4

Copied from a review of 2026-12-01 and compared with the code on 2026-12-22. The review
itself was deleted, because the user will redo it after the cleanup. Nothing here was
tested on the live server. Numbers are the review's.

**1. Every guest can reach unauthenticated services on the bridge.** Donnager no longer
runs untrusted workloads, so the review's entry point is gone, but the services are still
open to any compromised guest:

- Thoth: Loki on 3100 (`auth_enabled = false`, so a guest can read every journal, push
  forged logs and ask for deletions), Prometheus on 9090, Tempo on 3200 and 4317. Grafana on
  3000 uses plain HTTP but needs a login.
- Behemoth: Traefik's dashboard and API on 8080 (also open on `tailscale0`), cAdvisor on
  8081.
- Anderson: Blocky's HTTP API on 80 and 443. Every machine: Alloy on 12345.

Suggested then: filter between guests on Tycho (`networking.firewall.filterForward` is
off), authenticate or unpublish the query ports, and add a deployment test. Filtering
forwarded traffic doesn't cover guests on the same bridge unless they are routed or
filtered in the nftables `bridge` family.

**2. A guest can take another guest's address or name.** Nothing binds a TAP to a MAC or IP
address, and internal names come from DHCP hostname claims with no reservations. TLS names
fail closed, but these links are plain HTTP: Alloy to Loki, Alloy to Tempo, and Traefik to
Grafana. A guest posing as Thoth would receive all logs and serve content, and receive
session cookies, under the real `grafana.cimbulka.net` certificate. Suggested then: fixed
addresses and names, and MAC and source address checks per TAP.

To prove a fix for 1 and 2, try from another guest to reach the ports above, take Thoth's
address, and claim another guest's name over DHCP. All should fail.

**3. The disks aren't encrypted.** The SOPS age key and every guest volume (Teleport's CA,
Pocket ID's database, Matrix data, AI provider logins) can be read by anyone who has a disk.
The realistic case is a failed RAID disk that is replaced and can't be wiped. Without
encryption, plan to rotate every secret after a disk swap.

**8. There are no backups of state that can't be recreated.** It exists only on guest
volumes: Matrix and MAS database passwords, MAS signing and encryption keys, Hookshot's keys,
Teleport's cluster state, Pocket ID's database and the AI provider logins. Synapse and MAS
refuse to create a missing credential again and say to restore it from backup. RAID1 doesn't
help against deletion, corruption or a break-in. Suggested then: encrypted off-site backups
of the volumes, or consistent dumps for the PostgreSQL databases, a tested restore, and the age recovery key kept offline.
