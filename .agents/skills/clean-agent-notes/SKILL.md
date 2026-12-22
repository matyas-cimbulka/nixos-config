---
name: clean-agent-notes
description: Check this repository's agent notes in docs/agents against the code, then fix or delete what is out of date and leave the diff for review. Use when the user or a scheduled agent asks to clean, check, refresh or prune the agent notes, or to find stale docs or finished briefs and plans.
---

# Clean agent notes

Agents trust the notes in `docs/agents/`, so one stale line misleads every later session.
This pass compares each note with the repository and leaves a diff that the user can check
from the evidence.

## Rules

- Never delete or change a user decision without asking, because only the user knows whether
  it still holds. It is marked **User decision**, or sits under a brief's Decisions or
  Rejected heading or the roadmap's Settled heading. A mark at the top of a note covers its
  principles, not descriptions of the code. If the code contradicts one, report it.
  When nobody can answer, leave it and report it.
- Edit only `docs/agents/`, and links elsewhere that your edits break. Report a wrong guide,
  `AGENTS.md` or configuration instead of fixing it, because those need the user's own change.
- Back every edit with evidence: a `file:line`, a command and its output, or a commit. An old
  date alone is not evidence that a note is wrong.
- Stay off the live server and don't open secrets. What only a live check can show stays in
  the note and goes in the report as unverified.
- Leave the changes uncommitted, because the user reviews the diff first.

## 1. Collect

Read `docs/agents/README.md` for the note rules, then list every file under `docs/agents/`,
including `briefs/`. The README and the briefs carry no `Last checked` date. Start with the
oldest dates. If the working copy already has changes there, copy `docs/agents/` to a temporary
folder first and diff against it at the end, so the report shows only your edits.

## 2. Check each note

Take the note claim by claim:

- **Paths, options, names, ports and versions:** search the code for each one.
- **Behaviour and design:** read the module that implements it.
- **Checks and commands:** confirm that the units, files and flags they name still exist.
- **Outside links and state outside the repository:** keep them, and report what you couldn't
  verify.

## 3. Fix

- **Wrong:** correct it if the code shows the right answer. Otherwise report it.
- **About something that is gone:** delete the claim, or the note if nothing else is left.
- **Repeats what the code plainly says, or another note:** delete the copy.
- **A finished brief or plan:** check that the work is on the remote's default branch. Move decisions
  that later work must respect into a note, marked as user decisions with their reasons, then
  delete the file. Moving them there keeps them, so it needs no question. Keep a brief whose
  work isn't merged.
- **Every claim compared with the repository:** set `Last checked` to today. Claims that only a
  live system or a website can confirm don't hold the date back once you report them. If you
  skipped anything else, leave the date and report what you skipped.

## 4. Verify

Search the repository for the name of every file and heading you removed or renamed, and check
that every relative link in `docs/`, `AGENTS.md` and `tests/README.md` points to a file and
heading that exist. Repeat until nothing is broken.

## 5. Report

Give one line per edit with its evidence, then what needs the user:

```markdown
**Changed**
- [note]: [what changed]. Evidence: [file:line, command or commit]

**Deleted**
- [note or claim]: [why]. Evidence: [file:line, command or commit]

**Needs you**
- [contradicted decision, wrong guide, or question]

**Not verified**
- [claim]: [what would verify it]
```

Leave out a heading with nothing under it. If every note was right, say so and list the notes
you checked.
