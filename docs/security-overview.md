# Security overview

Review date: 2026-12-01. Scope: the working copy of this repository, including
the uncommitted AI gateway changes. This is a review, not a penetration test;
nothing was deployed, booted, or probed.

## Method and evidence

Every file under `modules/`, `scripts/`, and `docs/` was read; the test suites
were not, beyond `tests/README.md`. Selected facts were
then confirmed by evaluating `nixosConfigurations.tycho` and its four guests.
Each finding carries one of these tags, following the reporting rule in
`AGENTS.md`:

- **[S]** source inspection only.
- **[E]** confirmed in the evaluated configuration.
- **[R]** depends on live behaviour and needs a runtime check.
- **[D]** third-party behaviour backed by a document listed under
  [References](#references). Third-party claims without this tag are from
  memory and unverified.

Not visible from this repository, and therefore not reviewed: the Tailscale
ACL policy, Cloudflare Tunnel public hostnames and Access policies, Pocket ID
clients/users/groups, Teleport state beyond the startup manifest, any Hetzner
firewall, Grafana alert rules, live machine state, decrypted secrets, and the
untracked `.mcp.json` (unreadable in the review sandbox).

## Status update (2026-12-06)

OpenSandbox, Docker and Kata were removed from Donnager, along with the sandbox
SSH agent, the Behemoth token issuer on 9443 and its PKI on Tycho. The review
below is unchanged; read it with these effects in mind:

- **Finding 1:** no sandbox workloads run on Donnager, so this entry point is
  gone. The unauthenticated bridge services remain reachable from every guest.
- **Finding 9:** resolved once `sandbox-personal-github-key` is also removed
  from SOPS and from the GitHub account.
- **Finding 12:** Donnager can no longer mint Node join tokens. The role breadth
  remains.
- **No longer applicable:** the "Sandbox enrollment" strength, the OpenSandbox
  operator key in finding 8, the `execd` image in finding 10, and Donnager's
  cAdvisor port and Behemoth's 9443 in the exposure table.

## Architecture and trust boundaries

Tycho is a bare-metal host with a public address (`modules/hosts/tycho/networking.nix:16`).
It runs four QEMU MicroVMs on one bridge, `microvm-br` (`10.77.0.0/24`), with
outbound NAT and no inbound port forwards (`modules/hosts/tycho/microvm-bridge.nix:4-39`).

| Machine | Role | Trust level |
| --- | --- | --- |
| Tycho | Hypervisor, SOPS root, DHCP/DNS for guests | Root of trust for everything |
| Behemoth | Traefik, Pocket ID, Teleport control plane, Matrix, AI gateway | Identity and access root |
| Anderson | Tailnet DNS (Blocky), Cloudflare Tunnel connector | Internet-adjacent |
| Thoth | Prometheus, Loki, Tempo, Grafana, Grafana MCP | Holds all logs |
| Donnager | Docker + Kata, OpenSandbox; runs AI agent workloads | Hosts untrusted code |

Untrusted input enters in two places: the internet (Tycho's public address and
whatever the Cloudflare Tunnel publishes) and sandbox workloads on Donnager.
The findings below are ranked from those two entry points.

### Evaluated inbound exposure [E]

TCP 22 is open on every interface of every machine (`services.openssh.openFirewall`
is left at its default). Additional per-interface openings:

| Machine | Interface | TCP | UDP |
| --- | --- | --- | --- |
| Tycho | `wan0` (public) | 22 | 41641 |
| Tycho | `microvm-br` | 22, 53, 9250, 12345 | 53, 67, 41641 |
| Anderson | `lan0` | 22, 80, 443, 9250, 12345 | 41641 |
| Anderson | `tailscale0` | 22, 53 | 53 |
| Behemoth | `lan0` | 22, 80, 443, 8080, 8081, 9250, 9443, 9464, 12345 | 41641 |
| Behemoth | `tailscale0` | 22, 80, 443, 8080 | – |
| Thoth | `lan0` | 22, 3000, 3100, 3200, 4317, 9090, 12345 | – |
| Donnager | `lan0` | 22, 8081, 9250, 12345 | 41641 |

Other evaluated facts: only `lo` is a trusted interface anywhere;
`networking.firewall.filterForward = false` and reverse-path filtering is
`loose` on all five systems; Docker is 29.9.1; `system.autoUpgrade` is off;
`users.mutableUsers = true`; `matyas` is the only normal user and has no
password set; `microvm@` services run as `microvm:kvm`.

## What is done well

- **Secret delivery.** One SOPS file, every value encrypted (checked: no
  cleartext top-level values). Secrets reach guests as systemd credentials via
  QEMU `fw_cfg` file references, not values on a command line or in the Nix
  store (`modules/hosts/tycho/microvms.nix:423-474`; microvm.nix
  `lib/runners/qemu.nix:147`). Each guest receives only its own credentials.
- **SSH baseline.** Keys only, no root login, `AllowUsers matyas`, modern
  KEX/cipher sets (`modules/profiles/server.nix:27-38`,
  `modules/users/matyas.nix:26`) [E].
- **Explicit exposure.** Listener interfaces are mandatory options with
  throwing defaults, and Docker-published ports are filtered in `prerouting`
  ahead of Docker's DNAT (`modules/containers/traefik.nix:102-114`,
  `modules/containers/pocket-id.nix:173-189`). One caveat: the
  `fib daddr type local` match does not cover traffic routed straight to a
  container address. Docker's documentation says remote hosts are denied such
  direct access by default, but also that published ports remain reachable by
  direct routing unless the host firewall restricts them [D]; check this at
  runtime before relying on a per-interface restriction.
- **Identity.** Teleport uses passwordless WebAuthn only
  (`modules/containers/teleport-control-plane.nix:29-35`). Pocket ID has
  sign-ups disabled. Grafana, Synapse, MAS, and LiteLLM have password login
  disabled and delegate to Pocket ID.
- **Matrix.** Federation, registration, guests, and URL previews are off;
  only client and media paths are routed (`modules/containers/synapse.nix:35-41,140`).
  Database networks are `--internal` and verified at start.
- **AI gateway.** Images pinned by digest, no published ports, inference
  limited to tailnet sources, a path allowlist for the dashboard, no prompt
  logging, cookies stripped on inference routes
  (`modules/containers/ai-gateway.nix:16-18,137-170`).
- **Sandbox enrollment.** Kata runtime verified before a token is handed
  over; token passed on stdin, three-minute TTL, revoked on exit; mTLS issuer
  whose CA key is deleted after issuing two leaves
  (`scripts/osb-personal-create.sh:40-56`, `modules/hosts/tycho/microvms.nix:390-414`).
- **Tests.** Per `tests/README.md`, the deployment suites assert ingress
  exposure and credential chains; new invariants from this review can be
  added there.

## Findings

| # | Severity | Finding |
| --- | --- | --- |
| 1 | High | Sandbox workloads can reach the whole guest bridge, including unauthenticated services |
| 2 | Medium | No anti-spoofing on the bridge; internal names and plain-HTTP links can be hijacked by any guest |
| 3 | Medium | No disk encryption on a hosted machine |
| 4 | Medium | SSH is exposed on the public address; one key gives passwordless root everywhere |
| 5 | Medium | One long-lived Tailscale OAuth secret is shared by three guests, including the sandbox host |
| 6 | Medium | Traefik holds the Docker socket and an unauthenticated API, and terminates TLS for the identity services |
| 7 | Medium | Cloudflare Tunnel ingress is managed outside the repository and the connector has unrestricted egress |
| 8 | Medium | No backups for irreplaceable, first-boot-generated state |
| 9 | Medium | The sandbox GitHub key can reach the deployment repository (latent) |
| 10 | Low | Most container images and one dev tool are not pinned by digest or revision |
| 11 | Low | Any Pocket ID user becomes a Grafana Viewer and can read all logs |
| 12 | Low | Donnager root can enroll arbitrary Teleport nodes; the human role matches every label |
| 13 | Low | Log content is attacker-influenced input for the Grafana MCP agents |
| 14 | Low | Manual patching, nested virtualisation, and an unfiltered forward path on Tycho |
| 15 | Low | A QEMU escape from any guest exposes every guest's credentials and volumes |
| 16 | Low | Hygiene: old test credentials in history, no ignore file, smaller gaps |

### 1. Sandbox workloads can reach the whole guest bridge (High)

OpenSandbox puts workloads on Docker's default bridge with no egress policy
(`modules/containers/opensandbox.nix:41`). Donnager has no nftables tables
beyond the stock firewall and the Tailscale metrics guard, no extra forward
rules, and no Docker daemon network restrictions [E]. Nothing configured
stops a workload's traffic from being masqueraded as Donnager, so it should
reach everything Donnager can: `10.77.0.0/24`, the internet, and probably the
tailnet under Donnager's `tag:vm` identity. That reachability is expected, not
observed [R]; the AI gateway runbook already flags the tailnet part as
unverified. The OpenSandbox server itself has a read-write Docker socket and
host networking (`modules/containers/opensandbox.nix:118-120`), which is
accepted by design and keeps its API on loopback.

On the bridge, these services accept unauthenticated requests from any guest:

| Service | Where | Impact |
| --- | --- | --- |
| Loki, `auth_enabled = false` | Thoth :3100 (`modules/services/loki.nix:32-36`) | Read every machine's journal, push forged logs, and submit deletion requests: retention and a delete store are configured, and `deletion_mode` defaults to `filter-and-delete` [D] |
| Prometheus | Thoth :9090 (`modules/services/prometheus.nix:51`) | Read all metrics and targets |
| Tempo | Thoth :3200, :4317 (`modules/services/tempo.nix:60,68`) | Read traces, inject spans |
| Grafana (plain HTTP) | Thoth :3000 (`modules/services/grafana.nix:124`) | Login still required; bypasses Traefik TLS |
| Traefik API and dashboard | Behemoth :8080 (`modules/containers/traefik.nix:137-139`) | Full routing configuration [D] |
| Alloy HTTP API | every machine :12345 | Component state |
| cAdvisor | Behemoth and Donnager :8081 | Container inventory and usage |
| Blocky HTTP API | Anderson :80/:443 (`modules/services/tailscale-dns.nix:140-153`) | Toggle blocking, DNS-over-HTTPS |

Recommendations, in order of value:

1. Give Donnager its own bridge (or route it instead of bridging it) and
   filter on Tycho with `networking.firewall.filterForward = true`, allowing
   only what Donnager needs: DNS, Loki push, Teleport/Traefik on 443, and the
   issuer on 9443.
2. On Donnager, drop sandbox traffic to RFC 1918 and `100.64.0.0/10` in
   Docker's `DOCKER-USER` chain, so workloads keep internet access but lose
   the bridge and the tailnet.
3. Put authentication in front of Loki, Prometheus, and Tempo, or bind their
   query ports to loopback and expose only ingestion to the bridge.
4. Add a deployment test asserting the above, and run the runbook's "not
   reachable from another guest" check from inside a sandbox.

### 2. No anti-spoofing on the bridge (Medium)

All guests share one layer-2 segment with no per-TAP MAC/IP binding
(`modules/hosts/tycho/microvm-bridge.nix:20-23`). Internal names come from DHCP
hostname claims (`dhcp-fqdn`, line 64); only Anderson has a reservation
(`modules/hosts/tycho/microvms.nix:152`). Root on any guest can therefore:

- Claim another guest's address or name [R]. `id.`, `grafana.`, and
  `teleport.cimbulka.net` resolve inside the bridge through
  `behemoth.internal.cimbulka.net` (`microvm-bridge.nix:59-62`,
  `microvms.nix:149`). TLS-protected names fail closed, but these links are
  plain HTTP: Alloy → Loki (`modules/microvms/*.nix` `lokiEndpoint`), Alloy →
  Tempo with `insecure = true` (`modules/services/alloy.nix:148-150`), and
  Traefik → Grafana (`modules/microvms/behemoth.nix:141-145`). Impersonating
  Thoth would capture all logs and serve content under the real
  `grafana.cimbulka.net` certificate, including receiving session cookies.
- Take `10.77.0.2`. The AI gateway's admin router treats that source address
  as the Cloudflare connector (`modules/containers/ai-gateway.nix:150`), so a
  bridge peer can reach the dashboard paths without Cloudflare Access. Pocket
  ID sign-in and the LiteLLM admin role still apply; one layer is lost, not
  authentication.

Recommendations: reserve every guest's address and name with `dhcp-host`, as
already done for Anderson; enforce MAC and source address per TAP on Tycho
(nftables `bridge` family) since a guest can change its own MAC; segment as in
finding 1.

### 3. No disk encryption on a hosted machine (Medium)

Tycho's disks are plain btrfs RAID1 (`modules/hosts/tycho/disko.nix:34-56`) [S].
The SOPS age key (`modules/hosts/tycho/default.nix:38`) and every guest volume
— Teleport's CA, Pocket ID's database and passkeys, Matrix data, provider
OAuth tokens — are readable by anyone with the disks. On rented hardware the
realistic case is a failed RAID member that is replaced and cannot be wiped.

Recommendation: LUKS under btrfs with remote unlock (initrd SSH or network-bound
unlock). If that is not worth the operational cost, record it as an accepted
risk and plan to rotate every secret in `sops.yaml` after any disk swap.

### 4. SSH on the public address; one key is root everywhere (Medium)

Port 22 is open on `wan0` [E]. The same single key is authorized on all five
machines (`modules/users/matyas.nix:15-17`), and `wheel` has passwordless sudo
(`modules/profiles/server.nix:13-16`). The SSH configuration itself is sound;
the issue is unnecessary exposure of a single factor, given that Tailscale and
Teleport (WebAuthn) both already provide access.

Recommendations: set `services.openssh.openFirewall = false` and open 22 only
on `tailscale0` (and `microvm-br`/`lan0` if wanted), keeping the provider's
rescue console as break-glass. Confirm the key is hardware-backed or lives in
an agent that requires approval. Passwordless sudo is consistent with the
"debugging account" intent in `AGENTS.md`; treat it as an accepted risk.

### 5. Shared, long-lived Tailscale OAuth secret (Medium)

`tailscale-vm-oauth` is delivered to Anderson, Behemoth, and Donnager
(`modules/hosts/tycho/microvms.nix:227-232,240-254,293-305`) and used with
`ephemeral = false; preauthorized = true` (`modules/services/tailscale.nix:52-55`).
An OAuth client secret used this way can register new pre-approved devices
under the client's tags [D]; unlike an auth key it is not single-use, and its
lifetime is whatever the client was created with (unverified). It is only
needed for the first join — each guest persists `/var/lib/tailscale` — yet it
is re-delivered on every boot, including to the machine that runs untrusted
workloads. Its scope and the ACLs for `tag:vm` are not visible here.

Recommendations: use a separate OAuth client and tag for Donnager (for example
`tag:sandbox-runner`) with minimal ACL grants; restrict each client to the
`auth_keys` scope for its own tag; consider delivering the credential only for
initial enrollment.

### 6. Traefik: Docker socket, open API, and TLS termination (Medium)

- The Docker socket is mounted into Traefik (`modules/containers/traefik.nix:125`).
  `:ro` protects the socket file, not the API; Traefik's own documentation
  treats unrestricted socket access as host access [D].
- `--api.insecure=true` serves the dashboard and API without authentication
  on 8080 (lines 137-139), and 8080 is allowed on both `lan0` and `tailscale0`
  (`modules/microvms/behemoth.nix:124-127`) [E]. Only the Prometheus scrape
  from Thoth needs it, and only on `lan0`. Traefik documents this flag as not
  for production [D].
- Traefik terminates TLS for Pocket ID and for Teleport's web and proxy
  endpoint (`modules/containers/teleport-control-plane.nix:107-117`). A
  Traefik compromise therefore yields Behemoth root via Docker and a position
  to hijack web sessions for both identity systems.

Recommendations: put a filtering socket proxy between Traefik and Docker
(read-only container listing); replace `api.insecure` with a metrics-only
entrypoint; remove 8080 from `tailscale0`; pin the image by digest (finding 10).

### 7. Cloudflare Tunnel is managed out of band (Medium)

The connector runs with a dashboard-managed token
(`modules/services/cloudflare-tunnel.nix:22`), so which internal services are
public is decided in Cloudflare, not in this repository. Anyone with that
Cloudflare account can publish any address Anderson can reach, and Anderson
can reach the whole bridge (finding 1) plus the tailnet as `tag:vm`. The
service has `DynamicUser` but no network restriction.

Recommendations: switch to a locally managed tunnel with ingress rules in Nix
so exposure is reviewable and testable; add `IPAddressDeny`/`IPAddressAllow`
to `cloudflared-tunnel` so it can reach only Behemoth:443 internally; protect
the Cloudflare account with hardware-key MFA.

### 8. No backups for irreplaceable state (Medium)

No backup job exists in the repository [S]. Several services generate secrets
on first boot that exist only on guest volumes: Matrix and MAS database
passwords, MAS signing and encryption keys (`modules/containers/mas.nix:141-155`),
Hookshot keys (`modules/containers/hookshot.nix:83-92`), the OpenSandbox
operator key, Teleport's cluster state, Pocket ID's passkey database, and the
provider OAuth state. The scripts refuse to regenerate and say "restore it
from backup". RAID1 does not protect against deletion, corruption, or
compromise. Losing Pocket ID or Teleport state is also an access-recovery
problem.

Recommendation: encrypted off-site backups of `/var/lib/microvms` volumes (or
application-consistent dumps for the PostgreSQL instances), with a tested
restore. Keep the age recovery key offline.

### 9. Sandbox GitHub key reaches the deployment repository (Medium, latent)

`sandbox-personal-github-key` is an unencrypted key held in an agent on
Donnager (`modules/containers/opensandbox.nix:123-146`), registered on the
GitHub account for both authentication and signing
(`docs/docker-sandboxes-gateway.md`, "Personal SSH agent on Donnager"). The
socket is not yet exposed to sandboxes. Once it is, an agent holding that
socket can push to any repository the account can write. If that includes
this repository, and its `main` is what you deploy, that is a path from a
sandbox to root on Tycho.

Recommendations before exposing the socket: use per-repository deploy keys or
a machine account with access only to the intended repositories; load the key
with destination constraints (`ssh-add -h github.com`); protect `main` here
with required review; use a different key for signing so agent-signed commits
are distinguishable from human ones.

### 10. Unpinned images and tools (Low)

Pinned by digest: LiteLLM, CLIProxyAPI, the gateway's PostgreSQL, and the
OpenSandbox server. Tag only [S]:

- `traefik:v3.7.17` (`modules/containers/traefik.nix:118`)
- `teleport-distroless:18.11.10` (`modules/containers/teleport-control-plane.nix:100`)
- `pocket-id:v2.19.1` (`modules/containers/pocket-id.nix:101`)
- Synapse, MAS, Hookshot, Element Web, and both `postgres:17.10-bookworm` uses
- `opensandbox/execd:v1.1.0`, which is injected into every sandbox
  (`modules/containers/opensandbox.nix:36`)

Also: `.codex/config.toml:3` and `.pi/mcp.json:5-9` run
`nix run github:utensils/mcp-nixos` at whatever the default branch currently
is, on the admin workstation; one Blocky denylist is fetched over plain HTTP
(`modules/services/tailscale-dns.nix:109`); and CLIProxyAPI is a third-party
image that holds subscription OAuth state (mitigated by digest pinning, no
published ports, and a bridge key).

Recommendation: apply the AI gateway's `tag@sha256:` pattern everywhere,
starting with Teleport, Pocket ID, Traefik, and `execd`; pin the MCP flake
reference to a revision; drop or replace the HTTP list.

### 11. Any Pocket ID user can read all logs through Grafana (Low)

Generic OAuth has `allow_sign_up = true` (`modules/services/grafana.nix:150`)
and the role expression falls back to `Viewer`
(`modules/microvms/thoth.nix:76`). In Grafana OSS a Viewer can query
provisioned data sources (unverified), which here means every journal line
from every machine. Whether this matters depends on who else has a Pocket ID
account. The admin group is spelled `grafan-admin`, consistently with
`docs/grafana-mcp.md`; a later "fix" on one side only would silently drop
admin rights.

Recommendation: remove the `Viewer` fallback so `role_attribute_strict`
rejects users outside the two groups, or restrict the Pocket ID client to a
group.

### 12. Teleport node enrollment and role breadth (Low)

Donnager holds a client certificate for the issuer and can mint Node join
tokens at will (`scripts/sandbox-token-issuer.py:54-59`). Node name and labels
are chosen by the joining node — the launcher itself sets them
(`scripts/osb-personal-create.sh:57-69`) — and `matyas-ssh` matches every
label (`modules/hosts/tycho/microvms.nix:277-284`). A compromised Donnager
could register a node named like a real host and wait for a session. Impact
is limited (certificate login, no password to capture, agent forwarding off in
the printed command), but the human user also carries `editor` and `auditor`
(line 289), so the Teleport passkey is equivalent to cluster admin plus root
on every node.

Recommendations: narrowing `matyas-ssh` by label does not help, because a
rogue node picks its own labels. The mitigations are isolating Donnager
(finding 1) and watching Teleport's audit log for unexpected node joins.
Accept the admin-equivalence as single-operator design. The issuer runs as root with Docker access and a
single-threaded handler (`modules/containers/teleport-control-plane.nix:121-139`);
it is mTLS-gated and firewall-limited to `lan0`, which is adequate.

`recovery.mode = "insecure"` on bound-keypair tokens (`microvms.nix:67,118`)
is the documented requirement for static keys (`docs/teleport-enrollment.md`);
the keys are per-machine and SOPS-protected.

### 13. Logs are untrusted input to the MCP agents (Low)

Loki content includes Traefik access logs for public requests, sandbox
container output forwarded from Donnager's journal, and anything pushed from
the bridge (finding 1). Both Grafana MCP bots read raw logs, and
`grafana-mcp-repo` may also call `update_dashboard`
(`modules/hosts/tycho/microvms.nix:18-41`). Treat log text as a prompt-injection
channel for any agent using these tools; keep the write-capable bot off
unattended workflows.

### 14. Patching and host hardening (Low)

- `system.autoUpgrade` is off and the nixpkgs lock is dated 2026-10-20 [E].
  Decide on an update cadence; the internet-facing pieces (kernel, OpenSSH,
  QEMU, Docker, cloudflared) follow that lock.
- The Teleport agent package is 18.10.0 while the control plane image is
  18.11.10 [E]; keep them aligned when bumping either.
- Nested virtualisation is enabled with `cpu = "host"` for Donnager
  (`modules/hosts/tycho/microvms.nix:211`, `modules/microvms/donnager.nix:38`).
  This is required for Kata and widens the KVM surface reachable from the
  least-trusted guest; it is another reason to isolate Donnager's network.
- Tycho forwards with `filterForward = false` and loose reverse-path
  filtering [E]. An on-link neighbour of `wan0` could have packets routed
  into `10.77.0.0/24` [R]; the hosting network normally prevents this, and
  enabling `filterForward` (finding 1) closes it regardless.

### 15. Single `microvm` user on the host (Low, inherent)

All guests run as the same host user [E]. If each `microvm@` unit's
credentials and volume images are readable by that user, as expected from
systemd and microvm.nix (unverified) [R], a QEMU escape from any guest exposes
every guest's secrets and disks without needing host root. It raises the
value of keeping the least-trusted guest (Donnager) as isolated as possible.
The host `/nix/store` is also shared read-only with every guest
(`modules/platforms/microvm.nix:17-24`), so all guests can read each other's
configuration; no secrets were found in store-bound files.

### 16. Hygiene (Low)

- History contains a `test` user with a trivial password, `wheel`/`docker`
  membership, and `PasswordAuthentication = true` on Anderson, Behemoth, and
  Thoth, removed on 2026-11-09 (`git log -S'password = "password"'`). Guests
  have ephemeral roots, so the account should not persist, but
  `users.mutableUsers = true` means it is worth confirming [R]:
  `getent passwd test` on each guest. No such user appears in Tycho's history.
- A history scan for private-key headers, `tskey-`, `sk-`, `glsa_`, and age
  secret keys found no matches. This is a pattern scan, not proof of absence.
- There is no ignore file, and `.mcp.json` is untracked. jj snapshots
  untracked files automatically; add an ignore entry before it is committed.
- Donnager is missing from Prometheus's system and Tailscale scrape targets
  (`modules/microvms/thoth.nix:44-48,84-88`), so the riskiest guest has logs
  but no metrics.
- The AI gateway's PostgreSQL sits on `ai-backend`, which has outbound access
  (`modules/containers/ai-gateway.nix:199,224`); it could use an internal
  network like the Matrix databases.
- Pocket ID trusts forwarded headers from the whole proxy subnet
  (`modules/microvms/behemoth.nix:102`), so any container there can spoof
  client addresses in its audit log.
- Traefik sets no HSTS or other security headers.

## Runtime checks to run

These cannot be established from source or evaluation:

1. From inside a personal sandbox: `curl` Thoth :3100/:9090, Behemoth :8080,
   and Behemoth's Tailscale address on 443. All should fail after finding 1
   is addressed.
2. From another guest: claim Anderson's reserved address and request an AI
   gateway admin path; send a DHCP request with another guest's hostname and
   check which address the name resolves to.
3. `getent passwd test` on Anderson, Behemoth, and Thoth.
4. Review the Tailscale ACL: what `tag:vm` and `tag:server` may reach, and
   who may reach port 22 and Behemoth :8080.
5. Review Cloudflare: published hostnames, Access policies, account MFA.
6. Through Cloudflare and from the tailnet, request encoded-traversal variants
   under `/ui/` and confirm only allowlisted LiteLLM paths are routed.
7. On Tycho: `ls -l /run/credentials/microvm@*.service` and the ownership
   under `/var/lib/microvms` (finding 15).
8. From another guest, add a route to Behemoth's Docker subnet via Behemoth
   and request a Traefik container address on 8080 and 443; both should fail.
9. Run the acceptance checks in `docs/ai-gateway.md`; they cover several
   properties this review could only read.

## References

- Traefik, API and dashboard security:
  <https://doc.traefik.io/traefik/reference/install-configuration/api-dashboard/>
- Traefik, Docker API access:
  <https://doc.traefik.io/traefik/reference/install-configuration/providers/docker/>
- Docker, port publishing and direct routing:
  <https://docs.docker.com/engine/network/port-publishing/>
- Loki, log entry deletion:
  <https://grafana.com/docs/loki/latest/operations/storage/logs-deletion/>
- Tailscale, OAuth clients:
  <https://tailscale.com/docs/features/oauth-clients>
- microvm.nix at the locked revision `4876e2ae2d`, `lib/runners/qemu.nix`
