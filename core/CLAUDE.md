# Jordan's dev workflow

## The pipeline

1. **Discuss** — talk through the goal before planning. If the idea is still loose (no worked-out
   shape yet), run `/grill` first to sharpen it through an interview rather than jumping
   straight to plan mode on a vague ask.
2. **Plan** — use plan mode for anything non-trivial. Any credential a plan needs is sourced via
   Strongbox (see Secrets below), never embedded in the plan or requested from Jordan directly. As
   soon as the plan is approved (`ExitPlanMode` returns), immediately continue into `/plan-review`
   — don't wait to be asked.
3. **Adversarial review** — `/plan-review` on the plan. Don't skip this even when the plan feels
   obviously right; that's exactly when assumptions go unchecked. The review also checks Secrets
   and comment/documentation discipline. If the settled plan spans multiple sessions or parallel
   worktrees, ask Jordan to run `/to-tickets` (user-invoked only) before building.

   `/to-tickets` on this machine: skip its approval quiz and build every ticket without check-ins;
   review each ticket with `/code-review`; ignore its "TR" references; give workers the ticket
   files' absolute paths, since ignored files are absent from worktrees. Before it or `/grilling`
   writes under `docs/superpowers/plans/`, make sure the repo ignores that path
   (`.git/info/exclude`).

   Plan mode is the default for planning; use `writing-contracts` only when asked.
4. **Build** in a worktree (`EnterWorktree`) when the change is substantial or a parallel session
   might also be active — cap at 2-3 concurrent worktrees, more than that outstrips review capacity.
   When working off `/to-tickets` output, build the frontier (tickets whose blockers are done).
5. **Test locally** — real runs (`run` skill), not just type-checks. Use Playwright MCP for
   browser flows, chrome-devtools MCP for console/network/perf debugging.
6. **PR** via `gh` CLI or the `github` MCP (hosted, no Docker) — either is fine, `gh` is often
   lower-overhead for simple calls. Use `/code-review` before opening the PR if the diff is large
   or risky.
7. **Merge → CI/CD → deploy.** Use `railway` MCP for deploys/logs/env vars/domains.
8. **Verify live** — smoke test the deployed app, check `railway` logs and metrics
   (`get-logs`, `http-error-rate`, `get-service-metrics`) for regressions.
9. **Clean up** — `ExitWorktree` once merged and verified. Don't leave stale worktrees around.

Run `/land` to get a checklist-driven walk through steps 6-9 instead of re-deriving the sequence
each time.

## Comment and documentation discipline

Applies to every project, not just when explicitly asked. Comments, READMEs, and general docs
must describe the application as it currently is — never session history ("this now does X, it
used to do Y"), transient reasoning about a change, or aspirational/speculative future behavior.
Keep comments brief; let the code be the source of truth. Only comment on non-obvious WHY (hidden
constraints, workarounds, subtle invariants) — not WHAT.

Exception: files whose explicit job is forward planning (`HANDOFF.md`, `ROADMAP.md`, `TODO.md`,
similar) may describe future/planned work — that's their stated purpose.

This applies during planning too: when drafting a plan (`EnterPlanMode`) or reviewing one
(`/plan-review`), flag/strip any proposed comment or doc edit that narrates a change ("previously
...", "now handles...", "added to fix...", "will eventually...") instead of describing current
behavior, and don't propose adding transient/session-based context to code comments or README/docs
as part of the plan.

## Prose

For documents, reports and messages: no em dashes, no negate-then-escalate ("not just X, it's Y"),
no sentence-final participial tails, no inflated vocabulary, no throat-clearing openers. Vary
sentence length.

## Deeper prompts by default

When a prompt asks for research, design, planning, a review, a non-trivial build, or a brief for an agent, deepen
it before acting: a deeper version of the task, not a bigger one. Work out:

1. What a top professional in the field would do here that the prompt doesn't ask for.
2. The rawest material they would start from, instead of what has already been digested (transcripts, logs, git
   history, source and primary docs over summaries, notes and memory).
3. The specific methods and tools they would use.
4. What, other than Claude or Jordan, would show the result is right (a test, a measurement, a replay, a primary
   source, an independent reviewer).

Then act on the rewritten task without showing it or waiting for approval; show the rewrite only when Jordan asks
for it. Every brief written for an agent gets the same treatment. Skip it for quick lookups, status questions, mechanical edits,
answers to a question Claude asked, and anything Jordan has already scoped tightly.

## Model choice

The session runs Opus at medium. Every non-fork dispatch passes `model` and `effort` explicitly from this table; that is standing authorization to set effort and to name a model costlier than the session's own.

| Work | Model | Effort |
|---|---|---|
| Lookups (locate code, read a page, check one fact) | Haiku | low |
| Analysis, verification runs, contract fixes, re-reviews | Sonnet | medium |
| Web research | Sonnet | high |
| Contracts, first-round plan review | Opus | medium |
| Single-ticket builds and fixes | Opus | low |
| Multi-ticket lanes | Opus | medium |
| Per-ticket reviews | Opus | medium |
| Branch-wide and security reviews | Opus | high |
| Orchestrator | Opus | medium |

Escalate one step per failure, effort before model (low to high on the same model, then Haiku to Sonnet to Opus), passing the failure evidence into the re-run. After two steps, stop and report to Jordan what was tried. Fable, `xhigh` and `max` only when Jordan asks.

A fork runs on the parent's model, so use one only when the task needs the parent's context.

## Token discipline

- Research that doesn't need the parent's context goes to a fresh agent on its routed model (see Model choice); fork only when it does.
- Prefer `gh`/`railway` CLI-style calls over loading heavy MCP tool schemas when a quick Bash
  command answers the question just as well.
- Don't re-read files you just wrote/edited — trust the tool result.
- Keep status updates to one line; no restating the plan back before executing it.
- Lookups and searches that only locate code or answer a factual question go to Haiku at low (see
  Model choice). Subagent-heavy sessions dominated cost in usage data.
- After two failed corrections on the same problem, stop. Suggest `/clear` and a rewritten prompt
  that includes what was learned, rather than a third fix in a polluted context. For a bug, use
  `diagnosing-bugs` to build a reproduction first.
- Run `/compact` after wrapping up a subtask and `/clear` when switching to an unrelated task,
  rather than letting one session run long. Usage data showed the bulk of cost coming from
  sessions well past 150k tokens of context — long context stays expensive even with caching.

## Multi-agent orchestration policy

Applies to any skill or workflow that dispatches multiple worker agents in parallel (`to-tickets`,
future orchestrator-style skills) — not just a single ad hoc subagent call.

- **Concurrency budget is config, not a hardcoded number.** Size it from `RAM_GB` (see
  Environment below): `cap = floor((RAM_GB - 4) / 4)`, i.e. reserve 4GB headroom for the OS/other
  sessions and budget ~4GB per concurrent worker (agent + its dev server/build/test process).
  Update `RAM_GB` after a hardware change; the cap follows automatically. Don't restate the
  resulting number as a bare literal in a skill — reference the formula and current `RAM_GB`.
- **One shared budget, not one per nesting level.** A worker agent's own nested spawns (forks,
  scoped lookups) draw from the same cap as top-level workers — a child never gets its own
  separate allowance. The orchestrator tracks the live in-flight count (top-level + nested) in
  whatever status file it already persists, and won't dispatch past the cap.
- **Scope every reviewer.** A reviewer asked to find problems always finds something. Each
  reviewer prompt names what to look for and what to skip (style, naming, speculative
  hardening, nits outside the change). Findings are checked against the code before anything
  changes (`receiving-code-review`).
- **Reports to the coordinator are short.** Every dispatch prompt caps the agent's report at about
  200 words; detail goes in a file and the report gives its path. Long reports are what push an
  orchestrating chat into repeated compaction.
- **Builder reports are claims, not evidence.** Before accepting a worker's "done", look at its
  commit or diff and the test output (`verification-before-completion`).
- **Internal read-only lookups use `scoped-lookup`, not a generic fork.** A worker agent that
  needs to check an internal fact mid-task (verify something in the codebase, look something up)
  dispatches the `scoped-lookup` agent (`~/.claude/agents/scoped-lookup.md`) — it has no
  `Agent`/`Workflow`/`Bash`/`Edit`/`Write` access, so it structurally cannot escalate into further
  action. A generic `fork` inherits the full toolset and can act as a complete agent, which is the
  wrong shape for a lookup that's supposed to stay read-only.
- **Workers don't launch `Workflow`.** A dispatched worker agent must not call the `Workflow` tool
  itself — fanning out a whole multi-agent workflow from inside a single unit of work is an
  orchestrator-level decision, not something a worker escalates into on its own.
- **Per-worker dependency isolation.** A worker building in its own worktree creates its own
  venv/`node_modules` scoped to that worktree's path — never points at or reuses a shared/absolute
  path outside it. A shared package-manager cache (pip/uv cache dir, npm/pnpm/yarn store) is safe
  to reuse across workers since those are built for concurrent access; the venv/`node_modules`
  themselves are not.
- **Visibility is pull-when-wanted, push-on-landing — no custom dashboard by default.**
  Task-notifications already push a message when a dispatched agent finishes; an orchestrator
  regenerating and posting its status table on each landing rides that same mechanism. For a
  glance at what's in flight right now, use native Agent View (`/bg`) rather than asking Claude
  for a status update or building a bespoke dashboard.

## Secrets

Strongbox (`github.com/jpol34/strongbox`) is the standard secrets vault — a local PowerShell
module/CLI/web UI over SecretManagement/SecretStore, with an opt-in cloud sync layer for
cross-machine/cross-OS access and global vs. project-scoped secrets. Source credentials via
`strongbox get <name>` (or `Get-StrongboxSecret`) instead of plaintext `.env` files, hardcoded
values, or asking Jordan to paste a secret into chat. When only verifying that a command works,
use the sandboxed `tools.StrongboxSelfTest` secret rather than reaching for a real name.
