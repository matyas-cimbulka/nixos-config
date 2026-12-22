# Teleport

Last checked: 2026-12-22

The user's guide is [Add a machine to Teleport](../guides/add-teleport-machine.md).

- The control plane runs in Docker on Behemoth. Each machine, Behemoth included, runs a
  native agent that connects to `teleport.cimbulka.net:443`. There is no enrollment broker.
- `modules/hosts/tycho/microvms.nix` creates a `<machine>-node` token for each public key in
  `deployment.teleportEnrollmentPublicKeys`. Behemoth applies the tokens when it starts, so it
  restarts before a machine with a new key. Don't run `tctl create` for these machines.
- Without a public key, a machine's agent and token are both left out.
- Tycho gives each VM its private key at boot and reads its own from SOPS. Tycho's DNS
  resolves the Teleport name to Behemoth's bridge address, so the TLS name stays the same.
- Agents keep the identity they were issued in `/var/lib/teleport`. Don't delete that volume
  to fix a join problem.
- `recovery.mode = "insecure"` is what Teleport requires for static keys. It doesn't turn off
  TLS. See Teleport's
  [static key docs](https://goteleport.com/docs/installation/agents/bound-keypair-static-keys/).
  Whoever has the key can join as that machine, so every machine has its own. Removing a
  token doesn't revoke an identity that was already issued.
- Donnager also joins Tailscale on its own, so `ssh matyas@donnager` works without Teleport.
- Removing a resource from the startup list doesn't delete it from Teleport.

After a change, check `tsh ls`, log in to each machine as `matyas`, and check that a machine
reconnects after a restart. `journalctl -u teleport` has the agent's errors.
