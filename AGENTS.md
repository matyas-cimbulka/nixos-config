# Repository guidance

Read and follow the [conditional composition principles](docs/agents/module-composition.md)
before reviewing or changing flake modules and profiles. They describe the agreed
target architecture; existing code may not yet follow it.

- For new and existing modules, prefer typed options and conditional composition
  within the owning module over adding separately named modules for configuration
  variants or integrations. Profiles explicitly select features and configure their
  options; applicable integrations remain on by default with explicit opt-out.
- Follow the [VCS configuration plan](docs/agents/vcs-configuration.md) when extending
  Git, Jujutsu, or development credential delivery.
- Names say what a machine is. VMs are named by role (`dns`, `ingress`). Hardware is named
  after solar system objects: the inner system for personal devices, the outer for remote
  servers, with distance and size hinting at the machine's. See
  [Machines and VMs](docs/agents/machines.md).
- The Matyas account on infrastructure MicroVMs is for debugging. Ephemeral homes
  are intentional; preserve tools and settings declaratively rather than adding
  home-directory persistence.

## Working with the user

The user wants the agent to write most of the code and still learn from it.

- **Design first.** Before a non-trivial change, give the approach, the Nix concept
  behind it and the main alternative, then wait for an OK. Explaining it first lets the
  user learn while the outcome can still change. Trivial edits, such as a typo or a
  value the user named, skip this.
- **Then build all of it.** After the OK, build the whole design, test it, commit it
  locally in small commits and report. Come back earlier only if the design proves wrong.
- **Ask for an explicit request** before pushing, deploying, editing secrets or touching
  the live server. An OK for a design doesn't cover these.
- A request to check or review something is not a request to change it.
- Ask one substantive question at a time. Use decisions already made in the
  conversation, the notes and the principles instead of asking again.
- Re-read files the user may have edited before relying on them.
- Report validation precisely. Source inspection and successful evaluation do not
  prove a build, deployment, or live service works.
- For changes intended only to reorganize configuration, compare evaluated
  outputs before and after where practical. Identify intentional behaviour
  changes separately.

## Deploys

**User decision (2026-12-08):** a change must work just by deploying it, also over
existing state, because the user doesn't want to run setup by hand.

- Don't hand the user seeding, migration or setup commands. Generate internal secrets on
  the host, in a way that is safe to repeat. SOPS is for secrets issued elsewhere.
- [Manual steps](docs/guides/manual-steps.md) lists only what is still needed after
  wiping the server and reinstalling from the flake: what, when and why it can't be
  automated. Deploys, checks, one-off tests, backup gaps and SOPS secrets don't belong
  there. Update it in the change that adds or removes a step.
- Package a check that has to run on the server as one command.

## Documentation

- `docs/guides/` is for the user: short, task-based and in plain words. Mark a command
  as untested until the user confirms it. Never write a secret value in any doc.
- `docs/agents/` is for agents. Follow [its rules](docs/agents/README.md), and read the
  note on a service before changing that service.
- Put facts about this repository and the user's preferences for it in `docs/agents/` or
  this file, not in one tool's private memory, so every agent sees them.
- A change that makes a guide or note wrong fixes it in the same change.

## Testing workflow

- Use test-driven development by default for configuration behavior changes and
  bug fixes. Add or update a focused test first, then run it and confirm that it
  fails for the intended reason before changing the implementation. An existing
  failing test that reproduces the issue satisfies this first step.
- Make the smallest configuration change that turns the focused test green.
  Re-run the affected suite and the composition suite, checking for regressions
  against the results before the change. Refactor only while preserving those results.
- Test the intended behavior through the real modules and merged configuration.
  Do not weaken or skip expectations merely to make the suite pass. Separate
  mistakes in test fixtures from actual configuration failures.
- Keep unrelated known failures visible and report them separately from new
  failures; do not expand a focused change to fix unrelated findings.
- Keep resolved failure history in Git rather than separate inventory files.
- For documentation, formatting, and behavior-preserving reorganizations, use
  appropriate existing checks and output comparisons rather than inventing a
  failing test. Choose build or runtime tests when evaluation cannot establish
  the behavior being changed.
- Follow [the testing guide](tests/README.md) for suite organization and commands.
  This workflow does not replace the design step or the rules on explicit requests.

## Nix style

- Group settings with a shared attribute prefix into one attribute set, such as
  `systemd.services = { ... };` or `sops = { secrets = { ... }; templates = { ... }; };`.
  Keep short lists on one line and avoid unnecessary wrapper blocks and blank
  lines. Prefer compact grouping without changing module or conditional boundaries.
- Avoid broad formatter changes during focused edits; preserve the repository's
  compact-list style.
