# Deploy the server

Tycho is the only machine you deploy. Its configuration includes the four VMs
(Anderson, Behemoth, Donnager and Thoth), so one command updates everything.

Run all commands on your Mac, from the root of this repository.

> You have confirmed the update command and the install command. Everything marked
> **untested** has not been confirmed on the real server yet.

## Update the running server

1. Check that the configuration evaluates:

   ```sh
   nix flake check --no-build --all-systems
   ```

2. Build on Tycho and switch to the result:

   ```sh
   nix run nixpkgs#nixos-rebuild -- switch --target-host matyas@tycho \
     --build-host matyas@tycho --elevate=sudo --flake .#tycho
   ```

   Your Mac can't build Linux systems, so Tycho builds its own. `tycho` is its
   Tailscale name. If Tailscale is down, use `matyas@188.40.66.246`.

3. Restart the VMs you changed. If you changed Behemoth, restart it first,
   because the others join Teleport through it (untested):

   ```sh
   ssh matyas@tycho sudo systemctl restart microvm@behemoth
   ssh matyas@tycho sudo systemctl restart microvm@thoth
   ```

   The switch should already restart a VM whose configuration changed. Until you
   have seen that happen, restart it yourself.

4. Check that everything runs (untested):

   ```sh
   ssh matyas@tycho systemctl --failed
   ssh matyas@tycho "systemctl status 'microvm@*'"
   ```

To go back to the previous version, run step 2 with `--rollback` after `switch`
(untested). That restores the software and configuration, not the data.

## Install from scratch

> **This erases both disks, including the data of every VM.** There are no
> backups yet. Everything in [Manual steps](manual-steps.md) has to be done
> again afterwards.

This is for the current server. A new server also needs its own disk IDs in
`modules/hosts/tycho/disko.nix`, network card and address in
`modules/hosts/tycho/networking.nix`, and hardware report in
`modules/hosts/tycho/facter.json`.

You need:

- Tycho's SOPS age key, the private key that decrypts the server's secrets. It is
  in 1Password, in the **Homelab AGE keys** item, under **tycho**. **Check that you
  can read it before you erase anything.** The server's own copy is at
  `/var/lib/sops-nix/key.txt`.
- The 1Password command-line tool, `op`, signed in.
- Your SSH key uploaded to Hetzner Robot.

1. In [Hetzner Robot](https://robot.hetzner.com), open **Servers**, choose the
   server, and open the **Rescue** tab. Choose Linux and your SSH key, and
   activate it. Restart the server within 60 minutes. The rescue system starts
   for one boot only.

2. Start `bash`, because the next steps don't work in fish, and stay in the same
   window. Forget the server's old SSH identity and check that you can log in
   (untested), then log out again:

   ```sh
   bash
   ssh-keygen -R 188.40.66.246
   ssh root@188.40.66.246
   ```

3. Put the age key into a temporary folder with the same layout as the server's
   disk (untested). The last command must print `1`:

   ```sh
   root=$(mktemp -d)
   install -d -m 755 "$root/var/lib/sops-nix"
   (umask 077; op read "op://Private/Homelab AGE keys/tycho/identity" \
     > "$root/var/lib/sops-nix/key.txt")
   grep -c '^AGE-SECRET-KEY-' "$root/var/lib/sops-nix/key.txt"
   ```

4. Install. This is the step that erases the disks:

   ```sh
   nix run --inputs-from . nixpkgs#nixos-anywhere -- --flake .#tycho \
     --build-on remote --extra-files "$root" --target-host root@188.40.66.246
   ```

   The server restarts into NixOS when it is done.

5. Delete the temporary copy of the key, also if the install failed (untested):

   ```sh
   rm -r "$root"
   ```

6. Log in with your own account (untested). Root login is disabled on the installed
   system, and every machine has a new SSH identity:

   ```sh
   for host in 188.40.66.246 tycho anderson behemoth donnager; do ssh-keygen -R $host; done
   ssh matyas@188.40.66.246 systemctl --failed
   ```

7. Work through [Manual steps](manual-steps.md) from top to bottom.
