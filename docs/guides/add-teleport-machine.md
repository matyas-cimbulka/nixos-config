# Add a machine to Teleport

Each machine joins Teleport once with its own key. The private half is a secret and
the public half goes into the configuration. Rebuilds don't repeat this, and the
existing keys also survive a reinstall of the server.

> **Untested:** the commands in this guide have not been confirmed yet.

## 1. Make a key

You need Docker and Tailscale running on your Mac. Replace `example` with the
machine's name. These commands need `bash`, not fish:

```sh
bash
name=example
mkdir -p "$HOME/teleport-enrollment"
chmod 700 "$HOME/teleport-enrollment"
docker run --rm \
  --add-host=teleport.cimbulka.net:100.119.128.83 \
  --mount "type=bind,source=$HOME/teleport-enrollment,target=/keys" \
  --entrypoint /usr/local/bin/tbot \
  public.ecr.aws/gravitational/teleport-distroless:18.11.10 \
  keypair create --proxy-server=teleport.cimbulka.net:443 \
  --static --static-key-path="/keys/$name.key"
```

The command prints the public key, a line that starts with `ssh-ed25519`, and
writes the private key to `~/teleport-enrollment/example.key`.

`100.119.128.83` is the `ingress` VM's Tailscale address. If Docker can't reach it, run the
same image on `ingress` with `--network host` instead of `--add-host`, and mount a
folder only root can read. Don't use `docker exec` in the running Teleport
container, because it can't reach the proxy.

Use a new key for every machine.

## 2. Add a machine that this repository manages

1. Save the private key as `<machine>-teleport-enrollment-key` in the
   [secrets file](edit-secrets.md#change-a-secret).

2. Add the public key to `deployment.teleportEnrollmentPublicKeys` in
   `modules/hosts/jupiter/default.nix`. Paste only `ssh-ed25519` and the text after
   it, without a comment. The machine's Teleport agent stays off until the key is
   there.

3. A VM needs nothing else: every VM in `modules/hosts/jupiter/microvms.nix` joins
   Teleport once its key is there. `identity`, `access`, `matrix` and `ai` are still
   waiting for theirs.

4. [Deploy](deploy-server.md#update-the-running-server). Restart `access` first, so
   Teleport learns the key, then the new machine.

5. Check that it joined and that you can log in:

   ```sh
   tsh ls
   tsh ssh matyas@example.jupiter
   ```

6. Delete the private key from your Mac:

   ```sh
   rm "$HOME/teleport-enrollment/example.key"
   ```

## 3. Add a machine outside this server

Use this for a machine that Jupiter doesn't run.

1. Make the key on that machine, so the private half never leaves it. The path must
   survive a restart:

   ```sh
   sudo install -d -m 700 /var/lib/teleport-enrollment
   sudo tbot keypair create --proxy-server teleport.cimbulka.net:443 \
     --static --static-key-path /var/lib/teleport-enrollment/example.key
   ```

2. Save this as `example-node.yaml` with the public key that was printed:

   ```yaml
   kind: token
   version: v2
   metadata:
     name: example-node
   spec:
     roles: [Node]
     join_method: bound_keypair
     bound_keypair:
       onboarding:
         initial_public_key: "ssh-ed25519 REPLACE_WITH_THE_PUBLIC_KEY"
       recovery:
         mode: insecure
   ```

   Teleport requires `insecure` for this kind of key. The connection is still
   encrypted, but anyone who has the private key can join as this machine.

3. Register it from your Mac. Teleport's admin tool, `tctl`, runs on the `access` VM:

   ```sh
   ssh -J matyas@jupiter matyas@access.jupiter.internal.cimbulka.net \
     sudo docker exec -i teleport-control-plane \
     /usr/local/bin/tctl create -f < example-node.yaml
   ```

4. In the machine's configuration, turn on the `teleport-node` and
   `teleport-enrollment` modules and set:

   - `deployment.teleport-enrollment.tokenName` to `example-node`
   - `deployment.teleport-enrollment.privateKeyFile` to the key's path
   - `deployment.teleport-node.proxyServer` to `teleport.cimbulka.net:443`
   - `deployment.teleport-node.labels`, for example `type = "server"`

   Keep `/var/lib/teleport` on permanent storage, separate from the key.

5. Deploy the machine, run the checks from step 5 above, and check again after a
   restart. If it doesn't join, read `journalctl -u teleport` on the machine.

A machine added this way is stored only in Teleport. After a reinstall of the
server, register it again with step 3.

If a key leaks or you retire a machine, remove its token by
running `sudo docker exec teleport-control-plane /usr/local/bin/tctl rm token/example-node`
on `access`. That stops new joins, but doesn't log out a machine
that has already joined.
