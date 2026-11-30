# Subscription AI gateway on Behemoth

LiteLLM serves both clients. Codex Responses uses LiteLLM's gateway-owned
ChatGPT OAuth login; Claude Messages uses CLIProxyAPI's Claude OAuth login via
an internal bridge key. PostgreSQL stores LiteLLM virtual keys and usage data.
There are no provider API keys or paid fallbacks. Wildcard routes send
`claude-*` to CLIProxyAPI and `gpt-*`/`codex-*` to ChatGPT, so new subscription
models need no deploy; `/v1/models` lists the IDs each provider reports.
Claude subscription bridging is unofficial and subject to Anthropic's terms.

## Before enabling

1. Check split DNS: on the tailnet, `ai.cimbulka.net` should resolve to
   Behemoth's Tailscale address through Anderson. One Traefik router serves the
   dashboard and inference on standard HTTPS port 443. Traefik's ACME DNS
   challenge supplies the origin certificate.
2. In the dashboard for Anderson's remotely managed Cloudflare Tunnel, add a
   public hostname `ai.cimbulka.net` with service
   `https://behemoth.internal.cimbulka.net:443`. Set **HTTP Host Header** and
   **Origin Server Name** to `ai.cimbulka.net`. Keep origin TLS verification
   enabled. Check origin resolution before publishing the Cloudflare hostname.
   Add a Cloudflare Access policy restricted to your admin identity for the
   public hostname; LiteLLM still requires Pocket ID and its admin role.
3. In Tailscale policy, only allow trusted clients to reach Behemoth's TCP 443
   for the initial test. Check for broader matching grants: adding a narrow grant
   does not override a broad one, and 443 also serves other Behemoth sites.
   Sandboxes reach the gateway over the LAN with their own virtual keys; Teleport
   users off the tailnet use the `ai-gateway` app (`tsh proxy app ai-gateway`).
   Tailscale grants cannot distinguish HTTP paths; LiteLLM
   still enforces its admin role on UI access and virtual keys on inference.
   Do not copy reusable Tailscale credentials into sandboxes.
4. Register a confidential Pocket ID OIDC client for LiteLLM, with the exact
   callback `https://ai.cimbulka.net/sso/callback`. Restrict the client
   to the intended admin where possible. Record your stable `sub` claim, not
   your email, for `oidc.adminSubject` below.
5. With SOPS, add the Pocket ID client's secret to `modules/hosts/tycho/sops.yaml`
   as `litellm-oidc-client-secret`. It reaches Behemoth through Tycho's
   SOPS → MicroVM → systemd credential chain.

   `ai-gateway-prepare` generates the internal secrets on first boot in
   `/var/lib/ai-gateway/secrets`: `master-key` (prefixed `sk-`, for emergency
   API access; copy it to your vault with `sudo cat`), `salt-key`,
   `database-password` and `bridge-key`. They live beside the database, so a
   volume backup holds both. A missing secret is regenerated: LiteLLM sets the
   PostgreSQL role password from `database-password` on every start, and the
   salt key protects only database-stored model credentials, which this
   gateway does not use (`store_model_in_db = false`).
6. Set the Pocket ID `oidc.clientId` and `oidc.adminSubject` in
   `deployment.ai-gateway` in `modules/microvms/behemoth.nix`. Tycho provisions
   the secret above whenever Behemoth enables the gateway. Build the Behemoth
   guest on x86_64 Linux, deploy Tycho, and restart Behemoth so it receives the
   new boot credentials and the gateway volume. The x86_64 guest build does not
   pull or exercise the pinned runtime images.

## Enroll providers on Behemoth

From a trusted admin terminal, run `sudo systemctl start ai-gateway-prepare`.
Confirm `/var/lib/ai-gateway` is mounted before enrolling. Use the exact
image references (including digests) in `modules/containers/ai-gateway.nix` for
`$lite_image` and `$bridge_image`. Run the login commands interactively, not
through a job that saves the terminal output.

```sh
sudo systemctl stop docker-litellm docker-claude-bridge
sudo docker run --rm -it --user 65532:65532 -e CHATGPT_TOKEN_DIR=/oauth \
  -v /var/lib/ai-gateway/chatgpt:/oauth --entrypoint python "$lite_image" \
  -c 'from litellm.llms.chatgpt.authenticator import Authenticator; Authenticator().get_access_token()'
sudo docker run --rm -it \
  -v /var/lib/ai-gateway/claude:/auth \
  -v /etc/ai-gateway/claude-enrollment.json:/bridge.json:ro "$bridge_image" \
  ./CLIProxyAPI -config /bridge.json -claude-login -no-browser
sudo systemctl start docker-litellm
```

Enable ChatGPT's device-code login on the account if required. For Claude, use
CLIProxyAPI's manual callback prompt; no callback port is published. Never
share the URL or paste the callback into a log or chat. Starting LiteLLM also
starts its PostgreSQL and CLIProxyAPI dependencies. Back up the data securely:
PostgreSQL needs a consistent database backup; both provider directories contain
rotating credentials and should be handled as secrets.

## Acceptance checks

- Open `https://ai.cimbulka.net/ui` from both a tailnet client and, with
  Tailscale disconnected, through Cloudflare. Sign in via Pocket ID, verify your
  `proxy_admin` role, and check that key list, creation, and revocation work.
  Check denial for a non-admin Pocket ID user. Verify emergency **API** access
  with the master key separately; browser master-key login is disabled.
- Create inference-only virtual keys owned by a non-admin principal, with only
  the intended models, an expiry, and request/token ceilings. Do not use a
  full-access or admin-owned key for a sandbox. Test from an approved device
  with neither provider logged in. Claude Code uses
  `ANTHROPIC_BASE_URL=https://ai.cimbulka.net` and a runtime
  `ANTHROPIC_AUTH_TOKEN` containing the virtual key. Codex uses a custom provider
  with `base_url = "https://ai.cimbulka.net/v1"`, `wire_api = "responses"`,
  `supports_websockets = false`, `requires_openai_auth = false`, and
  `env_key = "LITELLM_API_KEY"` containing the virtual key at runtime.
- Run a streaming tool call on both routes. Restart the services, test again,
  and check actual OAuth refresh when due. Verify independently that revoking
  one key leaves another working and that failed subscription auth does not
  trigger a different provider. The model list is not an inference smoke test.
- Check that `https://ai.cimbulka.net/` redirects to `/ui` and that the UI login
  goes straight to Pocket ID. Through Cloudflare, with Tailscale disconnected,
  verify Cloudflare Access challenges unauthenticated requests before they reach
  the origin. From Tailscale, verify inference succeeds with a virtual key and
  the same key cannot administer LiteLLM. Verify CLIProxyAPI
  and PostgreSQL aren't reachable from outside their Docker network.

## Observability and follow-ups

LiteLLM serves an authenticated `/metrics` endpoint with request, error,
latency and token metrics. There is no unauthenticated metrics publication or
Thoth scrape grant yet. Behemoth's existing container monitoring and journal
logging cover the containers; debug and payload logging are off. Gateway costs
are not proof of billing or remaining subscription allowance. Readiness checks
PostgreSQL, not whether upstream credentials or quotas are still valid.

Langfuse belongs on Thoth, with its **client instrumentation and scoped runtime
telemetry configuration provisioned inside the sandboxes**. A gateway callback
alone cannot capture local tool execution or complete agent traces. Plan a
separate telemetry endpoint and credential, redaction and retention before
collecting content. Do not bake telemetry secrets into the image.

Hindsight is **agent memory**, separate from metrics and traces. Plan opt-in
memory banks with project-level access and a separate model/embedding decision.
Do not automatically feed trace data into memory.
