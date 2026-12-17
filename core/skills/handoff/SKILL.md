---
name: handoff
description: Use when ending a work session, switching context, or before /clear on a long session — writes a cold-start pickup note (goal, state, in-flight work, exact next step, decisions, read-first files) so a fresh session with no chat history can resume correctly
---

# Handoff

Write a note that lets a fresh session, with no access to this conversation, resume the work
correctly. The reader is the next Claude session first, Jordan second.

## Run First

In each repo the work touched (skip any that is not a git repo, and say so in the note):

```powershell
git branch --show-current
git log --oneline -5
git status --short
git worktree list
```

Also list anything still running that this session started: background agents, shells, dev
servers, sweeps. Each one is either finished before the handoff, stopped by its own id, or recorded
as in flight with how to check on it. A new session cannot receive an old session's agent reports,
so prefer waiting for agents to land before writing the note.

## State to Capture

- **Goal:** one or two lines on what the project is for and what this stretch of work is building.
  Enough that the next session does not optimize for the wrong thing.
- **Read first:** absolute paths of the durable files that hold the detail (plan or contract,
  decision register, status file, worker rules, research). Link them; do not copy their contents.
  Name the order to read them in.
- **Where things stand:** repos, branches, last commit, open PRs, worktrees, uncommitted changes
  (say whose they are and whether to keep them).
- **Last completed:** specific. Task, file, commit, check that passed.
- **In flight:** anything started and not landed, with how to check on it.
- **Exact next step:** specific enough that no docs need reading to start (e.g. "dispatch a builder
  for M1 per the contract; gate with `fp-gate.sh <branch>`").
- **Decisions made this session:** non-obvious choices with a one-line reason. Point to the
  register row if one exists instead of restating it.
- **Set aside:** anything explicitly deferred, why, and until when. Use the words "set aside" so
  future sessions can grep.
- **Open questions:** unresolved items, and whose call each one is.
- **Unverified:** claims the next session should not treat as fact (guesses, untested
  assumptions, checks skipped). Keep these apart from verified state.

In a Workshop project (`canvas status` succeeds), the Canvas already holds the in-flight claims,
decisions and frontier. The note points at the Canvas paths `canvas summary`
prints and adds only what the Canvas can't hold (goal, read-first files, unverified claims).
It copies no in-flight table and no decision list.

## Rules

- Keep it short: a pickup note, not a transcript. Aim for under ~120 lines; the linked files carry
  the depth.
- State no rules. A rule Jordan gave in chat goes into the House Rules list with `canvas rule add`
  before the note is written. On a machine without the list (`~/.claude/rules/house/rules.md`), propose
  it to Jordan for the machine's own part, `~/.claude/dotclaude-local/CLAUDE.md`, and until it is there
  list it under **Open questions** as a rule waiting to be recorded.
- A constraint on one piece of running work ("don't restart X until Monday") is state: it goes with
  that item under **In flight**.
- Never commit the note: keep it out of git, and add it to `.gitignore` if it isn't ignored.
- No personal details (names, emails, addresses). A Strongbox secret appears only by its name.
- It is a forward-planning file, so describing next steps is fine. Do not narrate the session's
  history beyond what the next step needs.
- Follow the rules in CLAUDE.md "Prose".

## Output

Write to wherever the project already keeps handoffs, matching the existing filenames rather than
inventing a scheme. In `relay` that is `docs/dev-setup/handoff-<topic>-YYYY-MM-DD.md`. Elsewhere,
look for a sibling of the project's other working docs (e.g. a plan's folder under
`docs/superpowers/plans/`) before falling back to the repo root. If a project status file exists,
update it to point at the handoff. Update the relevant project memory entry if state has
meaningfully changed.

End with:

1. A condensed version of the note so Jordan can confirm it before closing.
2. A one-line resume prompt Jordan can paste into the new session, naming the handoff's absolute
   path, e.g. `Read C:\...\handoff-footprint-2026-12-12.md and continue from its next step.`
3. If the session was long or hit repeated friction, a one-line suggestion to run `/retro` before
   closing it, while the transcript is still the current session.
