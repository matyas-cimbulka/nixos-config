# AI gateway

Last checked: 2026-12-22

LiteLLM on the `ai` VM (`modules/containers/ai-gateway.nix`) serves Claude Code and Codex
from the user's own subscriptions. Setup by hand is in the user's
[manual steps](../guides/manual-steps.md#5-sign-in-to-the-ai-subscriptions).

## Design

- Codex requests use LiteLLM's ChatGPT OAuth login. Claude requests go through
  CLIProxyAPI, which holds the Claude OAuth login. LiteLLM reaches it with an internal
  key.
- There are no provider API keys and no paid fallback. A failed subscription login must
  not move a request to another provider.
- `claude-*`, `gpt-*` and `codex-*` are wildcard routes, so new models need no deploy.
  `/v1/models` lists the IDs each provider reports. It doesn't prove inference works.
- Using a Claude subscription this way is unofficial and subject to Anthropic's terms.
- `ai-gateway-prepare` creates `master-key`, `salt-key`, `database-password` and
  `bridge-key` in `/var/lib/ai-gateway/secrets`, next to the database, so one volume
  backup covers both. It creates a missing one again. That is safe: LiteLLM's service
  sets the database password on every start, and the salt key only protects model
  credentials stored in the database, which `store_model_in_db = false` turns off.
- `master-key` is for emergency API access: read it on `ai` with `sudo cat`.
  Signing in to the dashboard with it is disabled.
- The two provider directories hold rotating credentials. Treat backups of them as
  secrets. PostgreSQL needs a consistent backup.

## State outside this repository

A reinstall keeps these. Recreate them only if they are lost.

- **Cloudflare Tunnel** (managed in the dashboard, connector on `ingress`): public
  hostname `ai.cimbulka.net`, service `https://ingress.jupiter.internal.cimbulka.net:443`, with
  **HTTP Host Header** and **Origin Server Name** set to `ai.cimbulka.net` and origin TLS
  verification on. Check that the origin resolves before publishing the hostname.
- **Cloudflare Access**: a policy that allows only the user's identity on that hostname.
- **Tailscale policy**: only trusted clients may reach `ingress` on TCP 443. A narrow
  grant doesn't override a broad one, 443 also serves the other sites, and grants can't
  tell HTTP paths apart.

## Access paths

- Tailnet clients resolve `ai.cimbulka.net` to `ingress` through the DNS VM.
- Teleport users outside the tailnet run `tsh proxy app ai-gateway`. The agent on `ai` serves
  the app, so it needs that VM's Teleport key.
- One Traefik route on `ingress` serves the dashboard and inference. LiteLLM itself enforces the admin
  role for the dashboard and a virtual key for inference.

## Client settings

- **Claude Code:** `ANTHROPIC_BASE_URL=https://ai.cimbulka.net` and
  `ANTHROPIC_AUTH_TOKEN` with the virtual key.
- **Codex:** a custom provider with `base_url = "https://ai.cimbulka.net/v1"`,
  `wire_api = "responses"`, `supports_websockets = false`, `requires_openai_auth = false`
  and `env_key = "LITELLM_API_KEY"`, with the virtual key in that variable.

Supply the key at runtime. Untrusted workloads get their own inference-only key, owned by
a non-admin, with a model list, an expiry and limits. Never give them an admin's key or a
reusable Tailscale credential.

## Checks after a change

Building the `ai` VM doesn't pull or start the container images, so check on the live system:

- `https://ai.cimbulka.net/` redirects to `/ui` and goes straight to Pocket ID, from the
  tailnet and through Cloudflare with Tailscale off. Cloudflare Access must stop
  unauthenticated requests first.
- The user has the `proxy_admin` role and can list, create and revoke keys. Another
  Pocket ID user is refused. The master key works for the API.
- A streaming tool call works on both routes, again after a restart, and after the OAuth
  tokens refresh.
- It still works from a device that isn't signed in to either provider, and a failed
  subscription login doesn't move the request to the other provider.
- Revoking one virtual key leaves another working. A virtual key can't administer LiteLLM.
- CLIProxyAPI and PostgreSQL can't be reached from outside their Docker networks.

## Monitoring

`/metrics` needs authentication and Prometheus doesn't scrape it yet. Container metrics
and logs are collected as for other containers. Debug and payload logging are off. The
costs LiteLLM shows are not the real bill or the remaining allowance, and its readiness
check covers only PostgreSQL.

## Ideas, not decided

- **Langfuse** would run on `monitoring`. A gateway callback can't see local tool runs or whole
  agent traces, so clients need their own instrumentation, endpoint, credential, redaction
  and retention. Keep telemetry secrets out of images.
- **Hindsight** is agent memory, not monitoring. It needs opt-in memory banks with access
  per project and a separate model choice. Don't feed traces into it automatically.
