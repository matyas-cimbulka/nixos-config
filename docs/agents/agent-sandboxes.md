# Agent sandboxes

Last checked: 2026-12-22

**User decision (2026-12-22):** agent sandboxes are still wanted, but with different
technology. No replacement has been chosen. The plan on the `feat/opensandbox` branch
(OpenSandbox on K3s with Kata) will never be built. The older plan on the local
`feat/agent-sandboxes` branch is dead too.

- Leave the `feat/opensandbox` branch alone. Don't use its `MANUAL_STEPS.md` or
  `docs/opensandbox-plan.md` as a source.
- Leave runtime inputs, such as a CA for outgoing traffic, to whatever starts the sandboxes.
  Don't build them into images.
- Don't reserve capacity for K3s or Kata.
- Start new sandbox work from fresh requirements. The deploy rules in `AGENTS.md` apply.
- OpenSandbox was removed from `main` on 2026-12-06. Donnager is empty except for the shared
  server setup, and keeps nested virtualisation and KVM access for `matyas`.
