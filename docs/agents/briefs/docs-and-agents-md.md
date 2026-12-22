# Brief: Docs and AGENTS.md

2026-12-22 · Source: `docs/agents/cleanup-roadmap.md`, section 1

> **A brief, not a plan.** Implementer, change it like this:
> - **Sketch:** change it freely.
> - **Open questions:** answer them from the code or by testing, and log the answer under Changes.
> - **Decisions, Rejected:** if a reason no longer holds or new evidence turns up, stop. Tell the user what you found and what you propose, and wait for their OK.
> - **Intent, Constraints:** change them only when the user asks or agrees.
> - After an approved change, edit the section in place and log it under Changes.

## Intent
Separate easy guides for the user from notes for agents, keep the agent notes from going stale, and make `AGENTS.md` fit how the user works now: the AI writes most of the code and the user still learns.

Done when:
- `docs/guides/` holds four guides: deploy the server, edit secrets, manual steps, add a machine to Teleport. All other docs are under `docs/agents/`.
- Every key in `modules/hosts/tycho/sops.yaml` appears in the secrets guide with where its value comes from.
- All links between docs resolve, and no doc describes OpenSandbox as current.
- A stale-note cleanup procedure is in the repo and has been run once on the new notes.

## Constraints
- Docs and agent instructions only: no Nix changes, so test results stay the same.
- No setup step disappears silently. List every dropped step and why in the final report.
- Commands the user has not confirmed are marked untested. Never put secret values in docs.
- `AGENTS.md` keeps its testing workflow, Nix style and validation-reporting rules, and the *Expanse* naming rule, which brief 2 decides.
- The composition model stays as it is; `AGENTS.md` keeps pointing to it.

## Decisions
**Working with agents (`AGENTS.md`)**
- Design first: before a non-trivial change, the agent gives the approach, the Nix concept behind it and the main alternative, then waits for an OK. The user learns while the outcome can still change. Trivial edits skip this.
- After the OK, the agent builds the whole design, tests it, commits locally in small commits and reports, because the AI should do most of the coding. It returns early only if the design proves wrong.
- Pushing, deploying, editing secrets and touching the live server always need an explicit request, because a design OK doesn't cover them.

**Human guides**
- Organize by task, not by service, so a reinstall doesn't mean reading every service's file.
- Manual steps lists only what is still needed after wiping the server and reinstalling from the flake. Each entry says what, when and why it can't be automated. Deploys, checks and SOPS secrets don't belong there. The user set this test on 2026-12-08.
- The deploy guide covers routine updates (`nixos-rebuild` from the Mac, building on Tycho) and a full install (nixos-anywhere from the Hetzner rescue system, with the SOPS age key copied during the install). The user wants the install documented now, although brief 4 will change it.
- Delete the Matrix migration doc, because the migration is finished. The MAS callback URL on the Pocket ID client moves to manual steps.

**Agent notes**
- Repo facts and preferences live in `docs/agents/`, not in one tool's private memory, so Claude, Codex and Pi all see them and changes show up in diffs. Move the "deploys converge unattended" rule there or into `AGENTS.md`.
- A change that makes a note wrong fixes it in the same change. Each note carries the date it was last checked.
- The cleanup procedure is a repo skill, so a scheduled agent or the user can start it by name. It may edit and delete notes, but lists its evidence and leaves the diff for review; user decisions are never deleted without asking.
- Finished briefs and plans are deleted after lasting decisions move into the notes, so agents don't read old plans as current. Git keeps them.
- Delete `docs/security-overview.md`; the user will redo the review after the cleanup. Copy the facts from findings 1, 2, 3 and 8 that briefs 2 to 4 need into the roadmap first, because it cites them.
- Record that agent sandboxes are still wanted, but with different technology, and that the plan on `feat/opensandbox` will never be built. Leave the branch alone.

## Rejected
- Explaining only afterwards, because the user would see choices after they were made.
- One guide per service or one big guide, because the first scatters reinstall steps and the second gets long.
- Archiving finished plans, because searches would still find them.
- A session-start reminder for the cleanup: the user wants a scheduled agent or a manual start, chosen later.

## Open questions
- What are the exact deploy and install commands, including the age key path? Draft from the config and tool docs, then ask the user to confirm.
- Which current manual steps only exist because nobody automated them? The modules answer this; list them for later instead of inventing a reason.
- Does Pi find skills in `.agents/skills`? Its docs answer this. Codex reads that folder; Claude reads `.claude/skills` and follows symlinks.
- Are the target list and the "three intended guests" in `tests/README.md` outdated? Compare with `tests/` and the evaluated checks, then add Donnager.

## Sketch
Sort each mixed doc by the reinstall test: needed steps go to a guide, design notes and acceptance checks to `docs/agents/`, finished one-offs go away. Keep the skill in `.agents/skills/` with a symlink from `.claude/skills/`.

## Changes
- 2026-12-22, deploy and install commands: the user gave the update command and confirmed the install command. Both age keys are in 1Password, and Tycho reads its own from `/var/lib/sops-nix/key.txt`. The other commands in the guides are marked untested.
- 2026-12-22, manual steps nobody automated: Pocket ID's groups and clients (it has an admin API), the Grafana service account (HTTP API), Grafana's contact point (file provisioning, once the webhook address is known), and Behemoth's Tailscale address in `modules/microvms/anderson.nix`. The guide marks them "Not automated yet".
- 2026-12-22, Pi: its docs say it finds `.agents/skills` up to the repository root, once the project is trusted. Codex's docs say it follows symlinks there.
- 2026-12-22, `tests/README.md`: outdated. There are four guests, and Donnager was missing from the build targets and deployment suites. Added.
- 2026-12-22, security findings: copied as they apply now, not word for word, because the code changed after the review. OpenSandbox is gone, Anderson has no DHCP reservation any more, and the AI gateway no longer trusts Anderson's address.
- 2026-12-22, cleanup procedure: run once on the new notes by a fresh agent. It removed one outdated clause from `module-composition.md` and showed gaps in the skill, which were fixed.
- 2026-12-22, Matrix: the user confirmed the old callback is already gone from Pocket ID, so that step was dropped.
- 2026-12-22, sandboxes: the user said the plan on `feat/agent-sandboxes` is dead too. Added to the sandbox note.
