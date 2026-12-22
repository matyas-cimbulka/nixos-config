# Manual steps

This is what is left to do by hand after you wipe the server and
[install it again](deploy-server.md#install-from-scratch). Everything else comes
from this repository. Do the steps in this order, because later ones need the
earlier ones.

Steps marked **Not automated yet** could probably be automated. The others can't,
for the reason given.

> **Untested:** these steps are taken from the configuration and the tools'
> documentation. Nobody has done a full reinstall with them yet.

## 1. Point Tailscale at the new machines

**When:** after every reinstall, before anything else. The `cimbulka.net` sites
don't work inside Tailscale until this is done.

1. In the [Tailscale admin console](https://console.tailscale.com/admin/machines),
   delete the old `jupiter`, `dns` and `ingress`. Rename the new ones if they got names
   such as `jupiter-1`. The first time, delete `tycho`, `anderson`, `behemoth` and
   `donnager` instead.
2. If the address of `dns` changed, set the new one wherever Tailscale's DNS settings
   use it as a nameserver.
3. Copy the new Tailscale address of `ingress`. Replace the old one, `100.119.128.83`, in
   `modules/microvms/dns.nix` and `tests/deployment/dns.nix`, in the
   [Teleport guide](add-teleport-machine.md#1-make-a-key), and in any public DNS
   record that uses it.
4. [Deploy](deploy-server.md#update-the-running-server) and restart `dns`.

**Why by hand:** Tailscale gives a machine a new address when it joins again, and
the configuration contains the old one. **Not automated yet.**

## 2. Set up Pocket ID

**When:** after every reinstall, straight after step 1. Until an admin exists,
anyone who can open the site can become the admin.

1. Open <https://id.cimbulka.net> and create the admin account. Use the username
   `matyas`, because it becomes your Matrix name and the alert bot obeys only that name.
2. Add a passkey.
3. Create the groups `grafan-admin` (Grafana administrators) and `admin` (Grafana
   editors), and add yourself to `grafan-admin`. The first name really is spelled
   that way in the configuration.

**Why by hand:** a passkey has to be created on your own device. Creating the
groups is **not automated yet.**

## 3. Create the Pocket ID clients

**When:** after every reinstall, or when you replace a client.

1. In Pocket ID, create three confidential OIDC clients:

   | Client | Callback URL | Who may use it |
   | --- | --- | --- |
   | Matrix | `https://mas.cimbulka.net/upstream/callback/01M82BRDFNG4EK61TR5Y0W3NHQ` | All users |
   | Grafana | `https://grafana.cimbulka.net/login/generic_oauth` | All users |
   | AI gateway | `https://ai.cimbulka.net/sso/callback` | Only you, if possible |

   The long code in the Matrix URL is `providerId` in
   `modules/microvms/matrix.nix`.

2. Pocket ID shows each secret once. Save them in the
   [secrets file](edit-secrets.md#change-a-secret) as `synapse-oidc-client-secret`,
   `grafana-oidc-client-secret` and `litellm-oidc-client-secret`.

3. Put the new IDs into the configuration. They are not secret:

   | Value | Setting | File |
   | --- | --- | --- |
   | Matrix client ID | `mas.clientId` | `modules/microvms/matrix.nix` |
   | AI gateway client ID | `ai-gateway.oidc.clientId` | `modules/microvms/ai.nix` |
   | Your own Pocket ID user ID (the `sub` value, not your email) | `ai-gateway.oidc.adminSubject` | `modules/microvms/ai.nix` |
   | Grafana client ID | `client_id` | `modules/microvms/monitoring.nix` |

4. [Deploy](deploy-server.md#update-the-running-server), then restart `matrix`,
   `ai` and `monitoring`.

**Why by hand:** Pocket ID keeps its clients in its own database, which a reinstall
empties. **Not automated yet:** Pocket ID has an admin API that can create clients.

## 4. Sign in to Teleport for the first time

**When:** after every reinstall.

1. Log in to the `access` VM through Jupiter and make a sign-up link for the `matyas` user,
   which the deploy has already created:

   ```sh
   ssh -J matyas@jupiter matyas@access.jupiter.internal.cimbulka.net
   sudo docker exec teleport-control-plane /usr/local/bin/tctl users reset matyas
   ```

2. Open the link and add a passkey.
3. If an agent uses one of the Grafana MCP bots, give it new join credentials. See the
   [Grafana note](../agents/grafana.md#grafana-mcp).

**Why by hand:** a passkey has to be created on your own device.

## 5. Sign in to the AI subscriptions

**When:** after every reinstall, or when a provider signs the gateway out.

Run this on the `ai` VM (`ssh -J matyas@jupiter matyas@ai.jupiter.internal.cimbulka.net`),
in a terminal that doesn't save its output. Never share the links
or codes it shows. If ChatGPT asks for it, first allow device-code login in your ChatGPT
account.

1. Remember the installed versions, then stop the gateway:

   ```sh
   bash
   lite_image=$(sudo docker inspect -f '{{.Config.Image}}' litellm)
   bridge_image=$(sudo docker inspect -f '{{.Config.Image}}' claude-bridge)
   sudo systemctl start ai-gateway-prepare
   mountpoint /var/lib/ai-gateway
   sudo systemctl stop docker-litellm docker-claude-bridge
   ```

   `mountpoint` has to say that the folder is a mountpoint. If a version comes out
   empty, copy the image name, including the part after `@`, from
   `modules/containers/ai-gateway.nix`.

2. Sign in to ChatGPT:

   ```sh
   sudo docker run --rm -it --user 65532:65532 -e CHATGPT_TOKEN_DIR=/oauth \
     -v /var/lib/ai-gateway/chatgpt:/oauth --entrypoint python "$lite_image" \
     -c 'from litellm.llms.chatgpt.authenticator import Authenticator; Authenticator().get_access_token()'
   ```

3. Sign in to Claude. Paste the callback address when it asks for it:

   ```sh
   sudo docker run --rm -it \
     -v /var/lib/ai-gateway/claude:/auth \
     -v /etc/ai-gateway/claude-enrollment.json:/bridge.json:ro "$bridge_image" \
     ./CLIProxyAPI -config /bridge.json -claude-login -no-browser
   ```

4. Start the gateway again. This also starts its database and the Claude part:

   ```sh
   sudo systemctl start docker-litellm
   ```

**Why by hand:** OpenAI and Anthropic only give access after you approve it in your
own account.

## 6. Create keys for the AI gateway

**When:** after every reinstall, or for a new device or tool.

1. Open <https://ai.cimbulka.net/ui> and sign in with Pocket ID.
2. Create a separate key for each device or tool. Choose the key type for AI APIs only,
   not full access. Allow only the models it needs, and set an expiry date and limits.
   For a tool you don't trust, the key must also belong to a user who isn't an admin.
3. Put the key into the tool's settings.
   [The AI gateway note](../agents/ai-gateway.md#client-settings) lists the settings
   for Claude Code and Codex.

**Why by hand:** the keys are in the gateway's database, which a reinstall empties,
and each one has to be copied to the device that uses it.

## 7. Create the Grafana service account

**When:** after every reinstall, or when you replace the token.

1. Sign in to <https://grafana.cimbulka.net> as a member of `grafan-admin`. If you
   joined the group just now, sign out and in again.
2. Create a service account named `grafana-mcp` with the **Editor** role, and a token
   for it.
3. Save the token as `grafana-mcp-token` in the
   [secrets file](edit-secrets.md#change-a-secret).
4. [Deploy](deploy-server.md#update-the-running-server) and restart `monitoring`.

**Why by hand:** Grafana can't create service accounts from its configuration files,
only on its website or through its API. **Not automated yet.**

## 8. Send Grafana alerts to Matrix

**When:** after every reinstall.

1. In Element, create the `#ops-alerts` room with encryption turned off, because the bot
   can't read encrypted rooms and you can't turn encryption off later. Invite
   `@_hookshot:cimbulka.net` and make it a moderator.
2. Send `!hookshot webhook grafana` in the room. The bot invites you to a private chat and
   sends the web address there. It starts with `http://127.0.0.1:9900/webhook/`. Treat it
   like a password.
3. In Grafana, add a **Webhook** contact point with that address. Give it a custom
   JSON payload with a `text` field that contains only whether the alert is firing or
   resolved, its severity, a short summary and a link to Grafana. Without `text`, the
   whole alert may be posted to the room. Keep resolved messages turned on.
4. Send alerts to this contact point in the notification policy.

If alerts don't arrive, use the check in the [Grafana note](../agents/grafana.md#alerts-to-matrix).

**Why by hand:** the room, the webhook and the contact point are in the databases of
Matrix and Grafana, which a reinstall empties. **Not automated yet:** Grafana can load
contact points from files, but the webhook address is only known after step 2.
