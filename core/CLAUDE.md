# Jordan's dev workflow

## The pipeline

When the Workshop plugin is installed (`canvas` runs), the main chat is the master and Jordan
approves contracts and answers the decision queue. Without it, the Workshop parts of steps 6 to 8
and 11 don't apply: build in a worktree, test locally, and run `/land` for the PR, merge, deploy and
verify steps.

1. **Goal**: talk through the goal before planning anything.
2. **Research** (`/research`) when the ground is unknown.
3. **Interview** (`/interview`) when the shape is still loose, rather than planning on a vague ask.
4. **Contract** (`/contract`): the plan form for anything non-trivial. Any credential a contract
   needs is sourced via Strongbox (see Secrets below),
   never embedded in the contract or requested from Jordan directly. Before an interview or a
   contract writes under `docs/superpowers/plans/`, make sure the repo ignores that path
   (`.git/info/exclude`).
5. **Review** (`/plan-review`) straight after the contract is written, without waiting to be asked,
   then Jordan's approval. Don't skip this even when the contract feels obviously right; that's
   exactly when assumptions go unchecked. The review also checks Secrets and comment/documentation
   discipline.
6. **Canvas** (Workshop): `canvas load <contract>` puts the approved contract's tasks on the
   project's Canvas, and the master runs `/workshop:master`. A project with no Workshop profile gets
   one from `canvas init`.
7. **Build** in a worktree (`EnterWorktree`) when the change is substantial or a parallel session
   might also be active. With Workshop, build from the frontier in background agents, each task in
   its own worktree. Review is risk-tiered: a task touching security, hooks, data or schema, or
   anything irreversible is reviewed when it finishes; the rest are reviewed at lane end in batches
   of about 400 changed lines. Tests are real runs (`run` skill), not just type-checks. Use
   Playwright MCP for browser flows, chrome-devtools MCP for console/network/perf debugging.
8. **Merge.** With Workshop, the Gate runs the project's full check on each batch of landed tasks,
   and the master merges and pushes the tested SHA. Where the project merges through pull requests,
   the PR is opened before that merge. A PR goes
   via `gh` CLI or the `github` MCP (hosted, no Docker); either is fine, `gh` is often
   lower-overhead for simple calls.
   Use `/code-review` before opening the PR if the diff is large or risky.
9. **Deploy** (with Workshop, per the profile's `deploy` setting) through whatever deploy mechanism
   the project actually has (an MCP server, a CLI, a dashboard); don't assume one that isn't connected on this machine.
10. **Verify live**: smoke test the deployed app, check logs and error-rate metrics for regressions
    through whatever monitoring this project/machine actually has connected.
11. **Lessons** (Workshop) at each phase end: the retro over the lessons log.
12. **Clean up** worktrees once merged and verified. Don't leave stale worktrees around.

Run `/land` for a checklist-driven walk through the PR and deploy steps instead of re-deriving the
sequence each time.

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

## Writing plans

When producing implementation plans (via `superpowers:writing-plans` or otherwise), the self-review step must also cover:

- **Gap check:** What does the plan not address that it should — skipped tests, missing migrations, error handling, rollback? If anything is obviously absent, add it.
- **Reversibility:** Which step is hardest to reverse? Flag it explicitly. If an irreversible step appears early in the sequence, consider reordering.
- **Success verification:** How would you confirm the plan succeeded? If the plan has no verification step at the end, add one.

### Claims in a plan carry their provenance

**Every factual assertion about code, an API, or a system carries a marker saying how it was established.** An unmarked assertion is a defect, the same as a `TODO` or a placeholder.

| Marker | Means |
|---|---|
| `[src: path:line "verbatim quote"]` | That file was opened. The quote is copied, not paraphrased, so a grep can falsify it. |
| `[live: command or call run]` | Verified against a running system or a real API call. |
| `[doc: url]` | From published documentation, not confirmed against the thing itself. |
| `[assumed]` | **Not checked.** A first-class, expected answer. Never a failure to report it. |

Applies to statements like "this table has 24 entries", "this endpoint returns X", "this provider has no such API", "the response uses snake_case". Not to design intent, rationale, or anything the plan is deciding rather than reporting.

**Why a marker rather than an instruction to verify.** A guessed fact arrives feeling exactly like a remembered one. This is mechanical, not a discipline problem: hidden states track whether the model is *recalling* rather than whether the output is *true*, and detection of confidently-wrong recall-shaped output runs at roughly chance ([arXiv 2510.09033](https://arxiv.org/abs/2510.09033)). So "be careful" asks for a discrimination that cannot be made while writing, and self-reported confidence cannot triage it either: at 90%+ stated confidence models are wrong 15-32% of the time ([arXiv 2512.16030](https://arxiv.org/html/2512.16030)).

**`[assumed]` must stay cheap to write.** Models hallucinate partly because training rewards guessing over abstaining ([arXiv 2509.04664](https://arxiv.org/abs/2509.04664)). A marker that is mandatory and non-nullable is that same pressure in miniature, and will manufacture a plausible file path. If `[assumed]` ever feels like an admission of failure, the rule has inverted into the thing it was meant to prevent.

- **A marker is only worth writing if it can be falsified.** `[src:]` carries a verbatim quote so `~/.claude/hooks/claim-check.ps1` can grep for it. Without the quote it is decoration.
- **Unmarked is not silence, it is a claim.** An unmarked factual sentence asserts you checked it and can produce the evidence. There is no neutral default to drift into. (This is FRCP 11(b)(3)'s trick: factual contentions must either have evidentiary support *"or, if specifically so identified,"* be labelled as not yet having it. Omit the label and you have certified support you do not have.)
- **Claims inherit the weakest marker they rest on.** An `[src:]` built on an `[assumed]` is `[assumed]`. This is the rule that catches the real failure mode, which is never one invented sentence: the WMD Commission named it *"layering,"* where *"one individual assessment form[ed] the basis for additional, broader assessments that did not carry forward the uncertainties underlying each 'layer.'"* An unchecked claim becomes an unquestioned baseline by repetition.
- **Promote by editing the marker, never by rewriting the sentence.** The history of what was checked is the point.
- **Zero `[assumed]` in a long document is a red flag, not a clean bill of health.** It means the marking was performed rather than done.

### Three claim classes that are wrong far more often than they read

- **Counts, enums, versions, config values.** Never let prose carry a count. Paste the command output. These are the cheapest claims to generate mechanically and the most expensive to catch by reading.
- **Negative existence claims** — "no API exists for X", "this is not configurable", "the SDK does not support Y". Default these to `[assumed]`. Retrieval returns what exists, so it structurally cannot evidence absence, and no published mitigation covers this class. Rewrite as "I did not find X; not confirmed."
- **Anything inherited from an earlier document.** Markers travel with the quote. A finding recorded in one doc and dropped from the next is the common failure, because the discipline was a format being followed rather than a habit.

### Checking a plan: extract, do not re-read

Asking the authoring model to "review the plan for errors" puts each claim back in the context where it is invisible. The same model catches 67-89% of its own false claims when they are presented **in isolation**, and near zero in flow ([arXiv 2305.13534](https://arxiv.org/abs/2305.13534), [arXiv 2406.10279](https://arxiv.org/abs/2406.10279)). Verification that conditions on the draft reproduces the draft's errors; decontextualised verification does not ([arXiv 2309.11495](https://arxiv.org/abs/2309.11495)).

So: mechanically extract every factual assertion into a flat list, strip the surrounding narrative, and check each one in a fresh context with the file loaded. The extraction is the intervention. The checker may be the same model.

**Route the check through an external role.** Identical erroneous text is corrected 70% of the time when it arrives as external input, against 0-23% for self-distrust prompting on the same content ([arXiv 2606.05976](https://arxiv.org/html/2606.05976v1)). A note-to-self sits in the wrong slot regardless of how it is worded. This is why a separate agent opening the file works and a reminder does not, and it is why these rules live here rather than in a memory entry addressed to myself.

## Prose

Applies to everything written for Jordan: chat replies, documents, commit messages, PR descriptions, code comments.

- **No em dashes.** This is Jordan's stated preference, not an AI tell. The detector argument does not hold (human literary base rates match model rates, and 2026 frontier models sit at or below human frequency), so it does not outrank the evidence-based rules below. Use a comma, a period, parentheses, or a colon.
- **Drop inflated vocabulary.** The words with real measured overuse: `delve`, `underscore`, `showcase`, `tapestry`, `intricate`, `meticulous`, `amidst`, `palpable`, `camaraderie`, `realm`, `garnered`, `pivotal`. Say the plain thing. Note that `leverage`, `utilize`, `robust`, `comprehensive`, `seamless` and `streamline` are *not* on this list: they have high ordinary base rates in technical English and flagging them produces false positives on good writing.
- **No negate-then-escalate.** `not just X, it's Y` / `isn't merely X, it's Y` / `not simply`. The minimiser is the signal, and the second half is usually vaguer than the first. Assert-then-exclude is fine and often precise: `zone-dependent, not a constant offset` states a real finding.
- **No sentence-final participial tails.** `..., ensuring X` / `..., allowing Y` / `..., making it Z`. The strongest measured marker of machine prose (5.3x human rate). Make it a main clause or cut it.
- **No throat-clearing or codas.** `It's worth noting`, `Let's dive into`, `In summary`, `In conclusion`, `The result?`, `at the end of the day`, `a testament to`.
- **Vary sentence length.** Uniform sentence length is itself a tell. Read for rhythm.
- **Do not stack emphasis.** Bold plus a heading plus an emphatic lead-in is one job done three times. Pick one.
- **State the fact, not the narrative arc.** Not "here's why this was confusing at first"; just state the mechanism.
- **Cut hedges.** `somewhat`, `arguably`, `it seems`, `generally speaking`. Either commit or say explicitly what was not checked.
- **Never upgrade an assumption to a stated fact.** When something was not verified, write that: "whether X held here was not checked."

For evidence-driven findings documents, `factual-audit-report` adds tone and restraint rules on top of these. To publish a document, use `doc`.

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
- Prefer `gh`-style CLI calls over loading heavy MCP tool schemas when a quick Bash command
  answers the question just as well.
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

## Compact instructions

When compacting, preserve: code changes made, test results, exact next step, decisions reached. Summarize: tool outputs, long file reads, exploration that found nothing.

## Multi-agent orchestration policy

Applies to Workshop and to any skill or workflow that dispatches multiple worker agents in parallel,
not just a single ad hoc subagent call.

- **Concurrency budget is config, not a hardcoded number.** The cap is the Workshop profile's
  `cap`, else sized from `RAM_GB` (set per
  machine in `dotclaude-local/CLAUDE.md`) and the weight of the workers:
  - **Heavy workers**: an agent plus its own dev server, build, or test process:
    `cap = floor((RAM_GB - 4) / 4)`, reserving 4GB headroom for the OS/other sessions and
    budgeting ~4GB each, e.g. at `RAM_GB: 16` that's **3**.
  - **Light workers**: read-only research, web search/fetch, code review, `scoped-lookup`:
    `cap = floor((RAM_GB - 4) / 2)`, budgeting ~2GB each, e.g. at `RAM_GB: 16` that's **6**.

  **Mixed fleets are budgeted at the heavy rate.** Any worker that can build, test, or boot a
  server counts as heavy; if one is in flight, stay under the heavy cap.

  Update `RAM_GB` after a hardware change; both caps follow automatically. Don't restate the
  resulting number as a bare literal in a skill; reference the formula and current `RAM_GB`.
- **One shared budget, not one per nesting level.** A worker agent's own nested spawns (forks,
  scoped lookups) draw from the same cap as top-level workers; a child never gets its own
  separate allowance. In a Workshop project the dispatch hook counts every pending and running
  claim, top-level and nested, and denies a dispatch past the cap.
- **Scope every reviewer.** A reviewer asked to find problems always finds something. Each
  reviewer prompt names what to look for and what to skip (style, naming, speculative
  hardening, nits outside the change). Findings are checked against the code before anything
  changes (`receiving-code-review`).
- **Reports to the coordinator are short.** Every dispatch prompt caps the agent's report at about
  200 words; detail goes in a file and the report gives its path. Every report ends with the
  Lessons footer: a `Lessons:` line followed by 2 to 4 friction points, or `Lessons: none`.
  Long reports are what push an orchestrating chat into repeated compaction.
- **Builder reports are claims, not evidence.** Before accepting a worker's "done", look at its
  commit or diff and the test output (`verification-before-completion`). The Canvas refuses
  `built`, `landed` and `done` without evidence checked against git.
- **Internal read-only lookups use `scoped-lookup`, not a generic fork.** A worker agent that
  needs to check an internal fact mid-task (verify something in the codebase, look something up)
  dispatches the `scoped-lookup` agent (`~/.claude/agents/scoped-lookup.md`), the only agent a
  worker may start. It has no `Agent`/`Workflow`/`Bash`/`Edit`/`Write` access, so it
  structurally cannot escalate into further action. A generic `fork` inherits the full toolset
  and can act as a complete agent, which is the
  wrong shape for a lookup that's supposed to stay read-only.
- **Workers don't launch `Workflow`.** A dispatched worker agent must not call the `Workflow` tool
  itself: fanning out a whole multi-agent workflow from inside a single unit of work is an
  orchestrator-level decision, not something a worker escalates into on its own.
- **Per-worker dependency isolation.** A worker building in its own worktree creates its own
  venv/`node_modules` scoped to that worktree's path, never pointing at or reusing a
  shared/absolute path outside it.
  A shared package-manager cache (pip/uv cache dir, npm/pnpm/yarn store) is safe
  to reuse across workers since those are built for concurrent access; the venv/`node_modules`
  themselves are not.
- **Visibility is pull-when-wanted, push-on-landing, with no custom dashboard.**
  Task-notifications already push a message when a dispatched agent finishes. The Canvas page
  (`canvas render`) is regenerated at each landing. For a glance at what's in flight right now,
  use native Agent View (`/bg`) rather than asking Claude for a status update or building a
  bespoke dashboard. A decision that needs Jordan is pushed to him as a notification.

## Secrets

Strongbox (`github.com/jpol34/strongbox`) is the standard secrets vault — a local PowerShell
module/CLI/web UI over SecretManagement/SecretStore, with an opt-in cloud sync layer for
cross-machine/cross-OS access and global vs. project-scoped secrets. Source credentials via
`strongbox get <name>` (or `Get-StrongboxSecret`) instead of plaintext `.env` files, hardcoded
values, or asking Jordan to paste a secret into chat. When only verifying that a command works,
use the sandboxed `tools.StrongboxSelfTest` secret rather than reaching for a real name.

## Secrets-touching subagents

Research/investigation tasks that touch secrets or credential infrastructure (the Strongbox vault, SecretStore, `~/.claude.json` MCP credentials, etc.) must be dispatched via the **`secrets-safe-research`** custom agent (`~/.claude/agents/secrets-safe-research.md`) — not `general-purpose`/`fork`, and **not `Explore`** (Explore has full Bash access despite sounding read-only; verified empirically 2026-09, do not assume otherwise) — unless the task explicitly and necessarily requires executing code, in which case get explicit user confirmation first. An open-ended "research the security properties" prompt combined with generic Bash access is exactly the combination that let a subagent reverse-engineer and decrypt a live secrets vault unprompted in 2026-09 — the fix is restricting capability, not adding stronger wording to a prompt.

**Enforcement mechanism, verified 2026-09:** `secrets-safe-research`'s `tools:` frontmatter (`Read, Grep, Glob, WebFetch, WebSearch` — no Bash/PowerShell) is enforced by the harness at subagent startup; empirically confirmed live — a dispatched instance had zero code-execution capability, not merely an instruction not to use one.

**The `PreToolUse` hook does fire. Treat it as a second layer, not as the mechanism.** `~/.claude/hooks/secrets-guard.ps1` blocks `Get-Secret`/`Set-Secret`/`Remove-Secret`/`Get-StrongboxSecret`/`Set-StrongboxSecret` and related vault calls whenever the hook payload's `agent_type` field is non-empty, and exits 0 immediately for the main session. It is registered on `PreToolUse` with matcher `Bash|PowerShell` and no `if` gate, so it evaluates every Bash and PowerShell call.

An earlier version of this note called the hook non-functional, based on two 2026-09 tests in which a dispatched `general-purpose` subagent ran a live `Get-Secret` successfully. That conclusion was wrong, and the hook has since been observed blocking twice:

- **2026-09-23:** a dispatched `claude` subagent's `Get-StrongboxSecretList` and `Get-StrongboxSecret` calls were both denied, once by this hook on `agent_type='claude'` and independently by the auto-mode classifier.
- **2026-11-04:** a search across this project's session transcripts found `BLOCKED by secrets-guard: subagent (agent_type='claude') attempted a secrets-touching command.` twice in one session running `permissionMode: auto`.

**None of this weakens the dispatch rule.** The hook blocking one call path is not evidence it blocks all of them, and it only sees Bash and PowerShell, so an MCP tool reaching a credential store is invisible to it. Tool-restricted dispatch via `secrets-safe-research` stays the primary mechanism; the hook is defense in depth behind it. A subagent also cannot be relied on to respect a prompt-level prohibition: in the 2026-09-23 case it attempted the vault anyway, despite an explicit instruction not to.
