# OpenSandbox on Donnager and a subscription-backed AI gateway

**Decision:** keep Docker Engine, Kata/QEMU, and the OpenSandbox server together on `donnager`. Tycho hosts Donnager; each sandbox gets its own Kata VM inside Donnager. Use ordinary OCI images built on Donnager. No Docker account or model credential is required to prove the runtime.

**Current evidence:** `/var/lib/docker` was mounted on ext4 and `docker run --rm --runtime=kata alpine uname -a` succeeded on live Donnager. Docker Sandboxes is no longer the target because it requires a vendor login. The OpenSandbox deployment below still needs its first live test.

## 1. Runtime prerequisites and acceptance criteria

1. Check nested KVM on Tycho and access to `/dev/kvm` on Donnager. Donnager declares a dedicated 64 GiB volume at `/var/lib/docker`. After deploying, verify `findmnt --mountpoint /var/lib/docker` before pulling images.
2. The guest configuration enables Docker Engine and registers the pinned nixpkgs Kata/QEMU shim as `kata` without changing the default runtime. Check `sudo docker info --format '{{json .Runtimes}}'` on Donnager. Run `sudo kata-runtime check`, then **`sudo docker run --rm --runtime=kata alpine uname -a`**. A successful nested VM boot is the gate for proceeding.
3. Run [OpenSandbox 1.2.1](https://github.com/opensandbox-group/OpenSandbox/tree/release-1.2.1) with its Docker backend and [secure runtime](https://github.com/opensandbox-group/OpenSandbox/blob/release-1.2.1/docs/guides/secure-container.md) set to `type = "kata"`, `docker_runtime = "kata"`. Give only the trusted server access to the Docker socket. Keep API and published workload ports on loopback, authenticate the operator CLI with a local management key, and allowlist a dedicated workspace directory.
4. From an SSH session on Donnager, use `osb` as a non-Docker operator to create a sandbox from a locally built image. Verify the actual workload uses the Kata runtime, enter its terminal, test workspace ownership and persistence, then destroy it. Measure a representative session before choosing concurrency or moving the runtime.

### Launch the first declarative environment

On an x86_64 Linux builder, `nix build --no-link .#checks.x86_64-linux.build-guest-tycho-donnager` builds the guest including the local CLI and workload archive. Deploy Tycho and boot the updated guest. The trusted server and execd images require registry access on first use; the workload image does not. On Donnager check `systemctl status opensandbox-prepare docker-opensandbox` and `curl -fsS http://127.0.0.1:8080/health`.

```sh
ssh matyas@donnager
osb sandbox create --image "$(cat /etc/opensandbox/dev-image)" --timeout 15m -o json
osb terminal <sandbox-id>
# In the workload: pwd; git --version; rg --version; exit
osb sandbox kill <sandbox-id>
```

Before killing the sandbox, from a separate administrative session identify the workload using `sudo docker ps` and run `sudo docker inspect --format '{{.HostConfig.Runtime}}' <workload-container-id>`; expect `kata`. The control-plane container is not the workload. Verify that neither port 8080 nor the workload's published execution port is reachable from another guest. Do not give workloads the Docker socket, operator environment file, or membership in the operator group.

`modules/packages/opensandbox-dev.pkgs.nix` defines the image with `dockerTools.buildLayeredImage`. Edit the Nix package list to change its tools. Its tag derives from the build, so a new build does not overwrite the environment of a running sandbox. For another environment, export another image from `modules/packages/opensandbox.nix` and include it in `deployment.opensandbox.images` in Donnager's profile. Deployment loads each archive into Donnager's Docker daemon; no push or registry login is required. New images apply to newly created sandboxes, not existing ones.

`/var/lib/opensandbox` is separate persistent storage for SQLite, the locally generated management key and allowlisted workspaces. Back it up and size it for the projects you plan to mount; the first smoke test uses no bind mounts. `osb` reads the key as a trusted operator, independently of the Docker group. A management key is not an inference credential and must not be given to agents.

### Deferred alternative: run Kata directly on Tycho

Revisit only if nested KVM fails or measured performance is unacceptable. Prefer moving **Docker, Kata and the OpenSandbox server together** to Tycho and leaving Donnager as an API client/provisioner. Do not expose Tycho's rootful Docker socket to Donnager: that would give the remote provisioner effective host-root authority. Replan workspace storage (bind paths belong to the daemon host) and secure access to both management and execution endpoints before moving. Provider OAuth secrets stay on the separate trusted gateway regardless of runner placement.

## 2. Add inference only after the shell test passes

| Caller | Destination | Credential used |
| --- | --- | --- |
| Claude Code or Codex in a sandbox | LiteLLM Proxy | A revocable LiteLLM virtual key for that sandbox |
| LiteLLM | CLIProxyAPI (Claude and Codex routes) | A dedicated CLIProxyAPI **client key**, not a provider OAuth token |
| CLIProxyAPI | Claude or ChatGPT subscription backend | The corresponding account's OAuth credential, refreshed by CLIProxyAPI |
| LiteLLM | Gemini | Gemini API key stored for this route only |

Use [LiteLLM's UI](https://docs.litellm.ai/docs/proxy/ui) for provider configuration and [virtual keys](https://docs.litellm.ai/docs/proxy/virtual_keys); plan persistent PostgreSQL storage for gateway configuration and keys. Keep [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) and LiteLLM in the trusted infrastructure, not in the sandbox runner. Only LiteLLM's inference endpoint needs to be reachable from sandboxes. Restrict both management interfaces to administrators. Keep the master key, bridge key and Gemini key runtime-only; persist CLIProxyAPI's rotating OAuth state on private writable storage. Do not put provider tokens into LiteLLM, sandbox images, logs or the Nix store.

Claude and Codex **must use their subscriptions**: no metered API fallback and no automatic substitution of Gemini. This is an unofficial OAuth bridge, not a provider-supported subscription API. In particular, [Anthropic's credential guidance](https://code.claude.com/docs/en/legal-and-compliance#authentication-and-credential-use) distinguishes native Claude Code login from intermediating subscription tokens. Upstream changes or account restrictions can break this design.

**Gateway acceptance:** test the actual Claude Code Messages and Codex Responses clients through LiteLLM with their native model aliases, streaming and a tool call. Confirm each route uses the intended subscription, with no provider API key configured. Verify fresh sandboxes need only their LiteLLM key, OAuth refresh survives a bridge restart, and revoking one virtual key leaves another working. Test Gemini separately with an explicitly authorized key/model. A models-list response alone does not establish any of this.
