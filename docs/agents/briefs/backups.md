# Brief: Backups

2026-12-22 · Source: [cleanup roadmap](../cleanup-roadmap.md), section 3 and security finding 8

> **A brief, not a plan.** Implementer, change it like this:
> - **Sketch:** change it freely.
> - **Open questions:** answer them from the code or by testing, and log the answer under Changes.
> - **Decisions, Rejected:** if a reason no longer holds or new evidence turns up, stop. Tell the user what you found and what you propose, and wait for their OK.
> - **Intent, Constraints:** change them only when the user asks or agrees.
> - After an approved change, edit the section in place and log it under Changes.

## Intent
Back up the VM volumes off-site every night, so that a dead server, a deletion or a break-in doesn't lose them, and so that a later reinstall brings the VMs back with their data. Store the volumes so that RAID1 can repair them.

One PR, built on `main` after the new layout and encryption (briefs 2 and 4 of the roadmap) are deployed. VM names below are those of the new layout.

Done when: `jupiter` builds, the test suites pass, and one packaged command, ready to run after the deploy, proves that a deleted volume comes back from the backup with its data. It uses a throwaway volume, because Jupiter holds real data by then. Backups count as working only when the user has run it.

## Constraints
- Don't start before the new layout and encryption are deployed. Deploying needs the user's explicit request.
- It works just by deploying it to the running Jupiter. Existing volumes keep their data. Images that were created without checksums are converted once, and an interrupted conversion loses nothing.
- A VM whose volumes exist starts without contacting the Storage Box. If the box is unreachable, only backups stop.
- A volume that should be in the backup is never replaced by an empty one because the box is unreachable, the backup repository isn't found or a restore was interrupted. The VM stays off instead.
- A backup that finds an expected volume missing fails. Otherwise the latest backup would lack that volume, and the next start would create it empty.
- A new volume is backed up unless the configuration excludes it.
- The user creates the Storage Box, creates the empty backup repository on it and edits the secrets file, all before the first deploy. Jupiter never creates the repository, because a wrong address would then look like a first install. Write a short guide for that one-time setup and for restoring. The configuration must build before those secrets exist.
- Update the notes, guides and naming rule in the same PR. Most manual steps are then needed only when there is no backup.

## Decisions
- Build it after the new layout and encryption are deployed, by the user's choice. The reinstall for those two starts fresh, because the old server holds nothing the user wants to keep. So nothing is migrated from it, and only later reinstalls benefit from the backups.
- Volumes stay raw image files on btrfs, but with copy-on-write on, because the user requires checksums. microvm.nix creates images with `chattr +C`. That turns checksums off, so RAID1 [can't tell which copy is good](https://github.com/kdave/btrfs-progs/blob/master/Documentation/ch-scrub-intro.rst). Images also keep the databases on a real disk and a VM's files out of Jupiter's filesystem. Slower random writes on the HDDs are accepted, because the databases are expected to be small.
- Back up from Jupiter, from one atomic btrfs snapshot of all volumes, because each PostgreSQL keeps its data and WAL on one volume, which makes the snapshot [a valid backup](https://www.postgresql.org/docs/17/backup-file.html) without dumps.
- Exclude the Docker disks, because their content is downloaded again, and Prometheus, Loki and Tempo, because the user accepts losing that history. Jupiter's own files are left out, because the flake and 1Password restore them. Tailscale state and SSH host keys are included, so that `dns` and `ingress` keep their addresses.
- Use restic, because it encrypts before upload, [Hetzner supports it](https://docs.hetzner.com/storage/storage-box/access/access-ssh-rsync-borg) and it can copy a backup to a second place later.
- Every night, keeping 7 daily, 4 weekly and 3 monthly copies, because losing one day is acceptable and the user finds more months excessive.
- The target is a 1 TB Hetzner Storage Box in Finland, because Jupiter is in Germany. It is the only off-site copy: losing both at once is unlikely, and a copy at another provider can be added later. The user's personal data will also have a copy on the workstation.
- The box is named `callisto`. Moons of a planet are storage that belongs to that server, which keeps planet names for servers.
- Hetzner takes daily snapshots of the box, because root on Jupiter can delete every backup it can write. Only these snapshots protect against that. Jupiter uses a sub-account that sees only its own folder, so the main login stays in 1Password.
- The encryption password and Jupiter's SSH key for the box are in the secrets file. The password is also its own item in 1Password, so a restore needs neither Jupiter nor this repository. A key made on Jupiter would have to be added to the box again after every reinstall.
- Restore a missing volume automatically before its VM starts, and create it empty only if the latest backup doesn't have it, because the user wants a later reinstall to bring the data back by itself. It also avoids starting an empty Pocket ID, where the first visitor can become admin.
- One command restores on purpose: a chosen VM from a chosen backup, or empty. It is needed because deleting an image no longer resets a VM, and because after a break-in the latest backup may be compromised.
- One alert, "no successful backup for 2 days", goes to Matrix, because it covers every cause and ignores a single missed night. It is defined in this repository and uses the Matrix contact point from manual step 8, so it reaches nobody before that step.
- One PR, because creating, backing up and restoring volumes can only be checked together.

## Rejected
- Backing up the old server, or copying its disks before the wipe, because the user keeps nothing from it.
- Shared folders (virtiofs), because every database write would go through an extra process and a VM's files would sit directly on Jupiter. Restoring single files would be easier.
- ZFS, because it replaces btrfs on the whole server, holds back kernel updates, complicates booting and would need another reinstall.
- LVM, because it has no checksums by itself. btrfs inside each VM, because it has no second copy to repair from.
- Borg, because it needs a matching Borg version on the box and offers nothing extra here.
- An append-only backup, because the user would have to clean up old copies from another machine.
- A third copy and a weekly check that downloads and verifies part of the backup: later, by the user's choice.

## Open questions
- Can Jupiter's sub-account see or delete the box's snapshots? Hetzner's docs don't say. Try it on the real box, before relying on them.
- Does restic over SFTP work for a sub-account on port 23? The docs support restic over SFTP but don't name the port. Test on the real box.
- Can Jupiter reach the box while all VMs are off, DNS included? Check its resolver settings.
- Do `dns` and `ingress` keep their addresses when their Tailscale state is restored? Check whether their keys make them ephemeral, then test with one of them. If not, manual step 1 stays.
- How slow do the images get with copy-on-write on HDDs? Measure write latency and fragmentation some weeks after the deploy, PostgreSQL first.
- Does 1 TB fit, and how long does a run take? Measure the first runs. Hetzner's snapshots count against the space.
- Can the create, back up, delete and restore cycle run in a NixOS VM test with a local repository? Try it on a Linux builder with KVM.

## Sketch
`services.restic.backups` on Jupiter, with its prepare and cleanup hooks for the snapshot. Volumes with `autoCreate = false`, and one script that restores or creates images before `microvm@<vm>` starts, shared with the restore command. Restore under a temporary name, then rename. A repository without backups means a first install. Restore one VM at a time, because the box allows 10 connections per account. Pin the box's [published host keys](https://docs.hetzner.com/storage/storage-box/general). Alloy already runs the systemd collector on Jupiter, which may be enough for the alert.

## Changes
- 2026-12-22: Moved after the new layout and encryption instead of going live with the reinstall, because the user wants those deployed first. Existing volumes therefore have to be converted, and the restore check must not touch real data.
