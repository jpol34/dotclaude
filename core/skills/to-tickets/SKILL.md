---
name: to-tickets
description: Break a plan, spec, or the current conversation into a set of tracer-bullet tickets, each declaring its blocking edges, published as one local file per ticket under docs/superpowers/plans/.
disable-model-invocation: true
---

# To Tickets

Break a plan, spec, or conversation into a set of **tickets**: tracer-bullet vertical slices, each declaring the tickets that **block** it.

Tickets are published as local files under a TR (see step 5). There is no issue-tracker or triage-label vocabulary to look up.

## Process

### 1. Gather context

Work from whatever is already in the conversation context. If the user passes a reference (a spec path, an issue number or URL) as an argument, fetch it and read its full body and comments.

### 2. Explore the codebase (optional)

If you have not already explored the codebase, do so to understand the current state of the code. Ticket titles and descriptions should use the project's domain glossary vocabulary, and respect ADRs in the area you're touching.

Look for opportunities to prefactor the code to make the implementation easier. "Make the change easy, then make the easy change."

### 3. Draft vertical slices

Break the work into **tracer bullet** tickets.

<vertical-slice-rules>

- Each slice cuts a narrow but COMPLETE path through every layer (schema, API, UI, tests): vertical, NOT a horizontal slice of one layer
- A completed slice is demoable or verifiable on its own
- Each slice is sized to fit in a single fresh context window
- Any prefactoring should be done first

</vertical-slice-rules>

Give each ticket its **blocking edges**: the other tickets that must complete before it can start. A ticket with no blockers can start immediately.

**Wide refactors are the exception to vertical slicing.** A **wide refactor** is one mechanical change (rename a column, retype a shared symbol) whose **blast radius** fans across the whole codebase, so a single edit breaks thousands of call sites at once and no vertical slice can land green. Don't force it into a tracer bullet; sequence it as **expand–contract**. First expand: add the new form beside the old so nothing breaks. Then migrate the call sites over in batches sized by blast radius (per package, per directory), each batch its own ticket blocked by the expand, keeping CI green batch to batch because the old form still exists. Finally contract: delete the old form once no caller remains, in a ticket blocked by every migrate batch. When even the batches can't stay green alone, keep the sequence but let them share an integration branch that all block a final integrate-and-verify ticket; green is promised only there.

### 4. Quiz the user

Present the proposed breakdown as a numbered list. For each ticket, show:

- **Title**: short descriptive name
- **Blocked by**: which other tickets (if any) must complete first
- **What it delivers**: the end-to-end behaviour this ticket makes work

Ask the user:

- Does the granularity feel right? (too coarse / too fine)
- Are the blocking edges correct: does each ticket only depend on tickets that genuinely gate it?
- Should any tickets be merged or split further?

Iterate until the user approves the breakdown.

### 5. Publish the tickets as local files

Publish the approved tickets as local files under a TR. Write one file per ticket to
`docs/superpowers/plans/<plan-name>-tickets/NNN-<slug>.md`, numbered from `01` in dependency order
so blockers come first. Each ticket's "Blocked by" names the files it depends on. Use the
per-ticket file template below: one ticket per file, never a single combined file.

The TR is the stakeholder-visible record; these files are the working decomposition and are
gitignored along with the rest of `docs/superpowers/plans/`. Do not publish to GitHub Issues, and
do not consult `/setup-matt-pocock-skills` for a tracker. There is no longer a choice to make.

Work the **frontier**: any ticket whose blockers are all done. For a purely linear chain that means top to bottom.

Do NOT close or modify any parent issue.

<local-ticket-template>

# <NN>: <Ticket title>

**What to build:** the end-to-end behaviour this ticket makes work, from the user's perspective, not a layer-by-layer implementation list.

**Blocked by:** the numbers/titles of the tickets that gate this one, or "None (can start immediately)".

**Status:** ready-for-agent

- [ ] Acceptance criterion 1
- [ ] Acceptance criterion 2

</local-ticket-template>

Avoid specific file paths or code snippets: they go stale fast. Exception: if a prototype produced a snippet that encodes a decision more precisely than prose can (state machine, reducer, schema, type shape), inline it and note briefly that it came from a prototype. Trim to the decision-rich parts, not a working demo, just the important bits.

### 6. Build the frontier — main chat as orchestrator

Once tickets are published, the main conversation stays the **orchestrator** — it does not build
tickets itself. It dispatches a subagent (`Agent`, `subagent_type: "claude"` unless a ticket calls
for something more specific) per frontier ticket, each in its own worktree (`EnterWorktree`).
Concurrency cap and shared-budget/scoped-lookup/no-nested-`Workflow` rules follow
`~/.claude/CLAUDE.md`'s Multi-agent orchestration policy — compute the cap from that policy's
formula and the current `RAM_GB` rather than hardcoding a number here. This is a hard ceiling on
total in-flight agents (top-level workers plus any nested `scoped-lookup` dispatches), not just a
worktree-slot suggestion. Dispatch every currently-unblocked ticket up to the cap in one batch
(parallel `Agent` calls in a single message), don't drip them in one at a time; anything beyond
the cap queues and dispatches as a slot frees up.

**Report size:** every dispatch prompt caps the agent's report to the orchestrator at about 200
words. Detail goes in a file, and the report gives its path. Verbose reports fill the
orchestrator's context and force repeated compactions.

**Dependency isolation per worktree:** each ticket-agent creates its own venv/`node_modules`
scoped to its own worktree path — never reuse or point at a shared/absolute-path environment
outside it. Sharing a mutable venv/`node_modules` across concurrently-building tickets risks one
agent's install silently changing versions under another's run. A shared package-manager cache
(pip/uv cache dir, npm/pnpm/yarn store) is fine and speeds up installs, since those are built for
concurrent access — only the venv/`node_modules` themselves need to stay per-worktree.

**Mid-build visibility:** rely on native Agent View (`/bg`) for a glanceable look at what's
currently in flight — don't build a custom dashboard for this, and don't wait to be asked for a
status update between landings.

**Before dispatching a ticket**, re-verify its blockers are actually merged into the base branch
(`git log`/`gh pr view` — not just marked done in the status table). A stale table entry (e.g.
from a compacted context) is not sufficient grounds to start a ticket against code that isn't
really there yet. Each dispatched agent starts by rebasing/branching from current base-branch tip,
not from whatever the worktree happened to have cached.

**Merges are serialized.** Builds and reviews run concurrently, but only one ticket merges into
the base branch at a time. Immediately before merging, an agent rebases onto the latest base
branch and re-runs CI on top of it; if that surfaces a conflict or break, resolve it as part of
that ticket rather than merging around it. This prevents two concurrently-landing tickets from
silently clobbering each other.

Exceptions that stop an agent and escalate to the orchestrator instead of resolving unilaterally:

- The code review turns up something that isn't a simple local fix: a flaw in the plan or ticket
  itself, not just the diff.
- The agent is **stuck**: one CI failure gets one self-fix-and-retry; a second failure on the same
  ticket, or no forward progress after a reasonable number of turns, stops and flags rather than
  looping. The orchestrator then surfaces it to the user rather than retrying indefinitely or
  quietly dropping the ticket.

**Before accepting a ticket agent's "done"**, verify it yourself per
`verification-before-completion`: read the branch's diff or commit and the test output against the
ticket's acceptance criteria. The agent's report alone never marks a ticket done.

**As each ticket lands** (merged and deploy-verified):

1. Mark it done in the persisted ticket state (see below) and recompute the frontier — any ticket
   newly unblocked because its last blocker just landed.
2. Immediately dispatch a fresh subagent for each newly-unblocked ticket, up to the concurrency
   cap (checking the persisted in-flight count first — see below).
3. Regenerate and post the ticket status table (title, status: done/in-progress/blocked/flagged,
   blocked by) so progress stays visible after every landing, not just at the start and end.
4. Stop the landed ticket's builder and reviewer agents by id. A finished agent left open keeps
   holding a slot and can sit idle for days.
5. Compare what has been dispatched against what has reported. A ticket marked in-progress whose
   agent never reported may never have started; re-check it and re-dispatch if needed.

**Persist orchestration state to a file**, not just chat: keep a running `TICKETS.md` alongside the
per-ticket files in `docs/superpowers/plans/<plan-name>-tickets/`, with the same table, updated at
every landing, plus one
line tracking the live in-flight count against the cap (`in-flight agents: N/cap`). Increment it
on every dispatch (including a worker's own `scoped-lookup` spawns), decrement on completion, and
never dispatch past the cap. This file, combined with the branch and PR state, is the source of truth the orchestrator re-derives the frontier and budget from, so a
context compaction or session restart mid-run doesn't lose track of what's done, in-flight, or
flagged.

At each phase boundary, write a handoff (`handoff` skill) and suggest the user continue in a fresh
session. Repeated compaction degrades the orchestrator's grasp of the run; a fresh session that
reads the handoff and `TICKETS.md` starts clean.

Repeat until every ticket is done. Review each ticket's work before the PR exists by dispatching a
code-review subagent against the working diff. The `/code-review` skill is PR-scoped (it reads a
pull request through `gh pr diff` and has no filesystem access), so it is the wrong tool at this
point in the cycle. Use it after the PR is open, if at all. Never batch review across tickets or
defer it until several have landed. Apply the review's findings per `receiving-code-review`:
verify each against the code, fix the real ones, and list the rejected ones with evidence.
