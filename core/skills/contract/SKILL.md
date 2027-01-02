---
name: contract
description: Use when you have a spec or requirements for a multi-step task, before touching code. Produces contract-form implementation plans — file maps, signatures, invariants, and acceptance criteria, not function bodies — capped at roughly 5 steps and 1-2 files per task across four task shapes. Also answers to the old name, writing-contracts.
---

# Contract

Write implementation plans as contracts: what a task touches, what it guarantees, and how to check
it did — never the code that satisfies the contract. See `reference.md` for why.

Rules that mention the **dev-cycle gate** exist for that automation. They bind only in a project
that has the gate; elsewhere, skip the citation gotchas and the gate-specific marker formats.

**Save plans to:** `docs/superpowers/plans/YYYY-MM-DD-<feature-name>.md` (a stated user preference
for location overrides this). When the project has a Workshop profile (`.claude/workshop.json`), the
folder is the profile's `plansPath` in place of `docs/superpowers/plans/`.

## Scope check

If the spec covers multiple independent subsystems, suggest splitting into separate plans, one per
subsystem, each producing working, testable software on its own.

## File map

Before writing tasks, map every file the plan will touch: exact path, create or modify, one line on
its responsibility. This is where decomposition decisions get locked in, and it drives the task
split below.

**When a task claims parity with an existing pattern elsewhere in the codebase** ("same as X",
"matches how Y already does it"), grep or list X's *entire* directory before finalizing this task's
file list — not just the one file whose shape you intend to copy. A pattern like per-product
permission checks typically spans more than one layer (a server-side gate and a client-side UI
affordance, a schema and its migration, a type and its serializer); copying only the layer you
happened to open first produces a file map that is complete relative to what you read, not relative
to what "same as X" actually requires.

**Name shared files.** When several tasks edit the same file (a registry of event types, a central
types file), the file map says so. Either order those tasks one after another or assign each task
the entries it adds. Parallel builders editing an unclaimed shared file collide in merge conflicts.

## Interfaces section

Give the plan one `## Interfaces` section. It declares each signature, type, table and job key that
more than one task uses, exactly once, with its full signature and its owning task in parentheses,
e.g. `` - `compileFilters(rules: Rule[]): { specs: Spec[]; skipped: Rule[] }` (T3.6) ``. Tasks
refer to these by name and never restate or extend a shared signature in prose. An amendment that
changes one edits this entry, so every consumer sees one version. Run
`py -I scripts/contract_lint.py <plan>` (in this skill's folder) after writing and after each
amendment. It flags a function declared with two different signatures, and a task that uses an
interface before its owning task in `## Execution order`.

## Verify before it goes in a checkbox

Three facts are cheap to check and expensive to get wrong once a checkbox is written from them —
check each before finalizing, don't carry them over from memory or convention:

- **The actual test command.** Grep the touched package's `package.json` for `scripts.test` (or the
  equivalent in another ecosystem) before writing any test command into an acceptance criterion.
  Different packages in the same repo can use different runners (vitest vs. jest vs. a framework's
  own test script) — a command that looks like a safe convention from elsewhere in the same repo can
  still be wrong for this package, and a subagent dispatched with it fails before touching the real
  work.
- **Hidden consumers of a type being extended.** When a task's Interface adds a variant to an
  existing shared union/enum, grep the whole repo for exhaustiveness guards over that type
  (`assertNever`, a `switch` with a `default` case asserting `never`, equivalent patterns in other
  languages) before finalizing the file map — not just the obvious producer/consumer sites. A
  non-obvious switch elsewhere that must now handle the new variant is a real file the plan touches,
  even if it's only ever a one-line no-op case.
- **The state of an app or account the user is asked to change.** Before a step or message asks for
  the change, look at what is there now: does the thing exist in that app, and is it signed in? If
  you can't look, mark it `[assumed]` and have the step start by looking.

## Tasks are contracts, not code

Each task states, in place of a function body:

- **Files** — 1-2 exact paths. A task touching more either covers work that should split, or
  describes two tasks. A path in a repo other than the plan's own carries a `<repo>:` prefix, for
  example `dotclaude:core/CLAUDE.md`.
- **Needs**: a `**Needs:**` line on every task, listing what must be settled before it starts:
  task ids, `lock:<name>`, `decision:<id>` and `event:<name>` needs, or `none`.
- **Shape** — one of the four below, named in the task header.
- **Interface** — signatures, types, and the invariants that must hold before and after. Not the
  implementation that satisfies them.
- **Error cases** — what can go wrong and what the task's responsibility is when it does.
- **Acceptance criteria** — concrete and checkable. "It compiles" or "it works" is not one; name
  the command, the input, or the observation that settles it. **Write each one as a markdown task
  checkbox** (`- [ ] <criterion>`), not a plain bullet: an executor ticks each box as it completes
  that criterion, and downstream automation (the dev-cycle gate's plan-completion and plan-format
  checks) parses checkbox items to verify a plan was actually finished and is in contract form —
  a plan with no checkboxes reads to that automation as empty, not as done.
  A task that calls an outside service has one criterion naming who must sign up, with what
  documents, and how long access takes. If access depends on a person's documents (an ID, proof of
  address), the task lists a `decision:<id>` need, opened with
  `--only-jordan` where a Canvas is used, so it is held until that person decides.

Cap each task at roughly 5 steps (acceptance-criteria checkboxes), excluding a final commit step.
A task needing more is a task that should split.

**Make the contract literal, not just implied by the Interface bullet.** Either add one plan-level
`## Contracts` heading near the top, stating the invariant(s) every task must hold, or put a
`**Contract.**` line inside each individual task restating its invariant in one sentence.
Downstream automation (the dev-cycle gate's plan-format check) looks for exactly one of those two
markers — a plan whose contracts live only inside prose Interface bullets reads to that check as
having no contract at all.

**Format the final commit step as its own checkbox, marked `**Commit.**`.** Not a bold label on a
line above the checkbox — the checkbox's own line must start `- [ ] **Commit.**`, e.g.:
`- [ ] **Commit.** \`git add <file> && git commit -m "<message>"\``. The gate's step-count cap
excludes this exact pattern from a task's step count; any other phrasing (a separate "Commit step"
heading, a checkbox worded differently) counts as one more ordinary step toward the 5-step cap.

## Four task shapes

- **TDD** — new behaviour with a clear pass/fail signal. Failing test first, minimal passing
  implementation, refactor only if needed, commit.
- **characterize-then-refactor** — changing existing code's structure without changing its
  behaviour. Extract the current behaviour into a numbered inventory before touching anything; diff
  the post-change inventory against the pre-change one; every pre-change item must still appear
  somewhere afterward.
- **verify** — the task's job is to check something and record the result (a probe, a grep sweep, a
  recount, a dry run), not to change code. State what "stop" versus "proceed" looks like before
  running it.
- **docs** — producing or editing a document; no code changes.

A task that needs a live resource (a live run, a real account, production-sized data, a held lock)
is a verify task, split from the code task it proves; the code task builds and tests without it.

A failure mode the contract guards against (a sleep, a 4xx, a timeout, token expiry) is a task with
a deterministic fault-injection test, never a run kept going to see it happen.

## Slicing tasks

- A task that delivers behaviour is a vertical slice: a narrow but complete path through the layers
  it touches, verifiable on its own, never one layer whose result shows only once other tasks land.
- Prefactoring that makes the change easy ("make the change easy, then make the easy change") is
  its own task, ordered first; the tasks it eases list it in their **Needs**.
- A wide refactor (one mechanical change, such as renaming a column or retyping a shared symbol,
  whose blast radius fans across the codebase) runs as expand, migrate, contract. One task adds the
  new form beside the old. Migrate tasks move call sites in batches sized by blast radius (per
  package, per directory), each needing the expand and each green because the old form still
  exists. A last task deletes the old form and needs every migrate task. When the batches can't stay
  green alone, they share an integration branch and all feed one integrate-and-verify task, the
  only point that promises green.
- Task titles and descriptions use the project's domain vocabulary and respect its ADRs.

## Comparisons section

Give the plan one `## Comparisons` section, placed right after `## Execution order`. It declares
every comparison against the current version, and every proof run, the plan contains; rule
`pipeline-order` says when to compare. The section sets no budget.
Each comparison is one list item with these seven fields:

- **Task**: the id of the task that runs it.
- **Decision**: the decision it informs.
- **Changes it**: the result that would change that decision.
- **Class**: must-not-regress, performance claim, or meant-to-differ.
- **Form**: the cheapest that answers it, in this order: a unit test or fixture, a golden master, an
  offline replay of a stored run, a slice with an A-A noise check, one full live pair. A full live
  pair only for a one-way door or a risk that shows only at scale.
- **Expected differences**: for meant-to-differ, the list of differences the change is meant to
  make; `none` for the other classes.
- **Cost**: machine hours and the resources it holds (locks, accounts, quotas).

When the plan has no comparison, the section reads `None.`:

```markdown
## Comparisons

None.
```

## No placeholders inside a task

"TBD", "implement later", "handle edge cases appropriately", or a reference to a type/function not
defined anywhere in the plan are plan failures at the task level, exactly as code-form plans forbid
them. A task that cannot yet be fully specified does not get written vaguely — split off whatever
part can be specified now as its own task, and leave the rest an explicit open decision in the plan
rather than a vague instruction inside a written one.

## `[assumed]` is legal; claims carry their provenance

Use the same marker convention project-wide claim discipline already uses: `[src: path:line
"quote"]`, `[live: command run]`, `[doc: url]`, or `[assumed]`. An `[assumed]` claim is a first-class,
expected answer, not a failure to report — it means the claim was not checked, stated plainly rather
than guessed and presented as fact.

Add an `## Assumptions` section listing every `[assumed]` claim the plan rests on in one place, so a
reviewer can check them without hunting through task prose for the marker.

### Citation gotchas (dev-cycle gate)

The dev-cycle gate's citation check is a naive scanner, not a markdown parser — it counts every
literal `[src:`, `[live:`, or `[doc:` substring in the file, then tries to fully parse each one.
Three ways this bites:

- **A `[src: path:line "quote"]` for code this plan's own task is about to change or delete will
  go stale the moment that task lands** — `[src:]` is checked against current HEAD forever, not
  against "HEAD at the time this was written." If the Background section quotes the *broken*
  version of a line that a task then fixes, use `[live: ...]` instead (a point-in-time
  observation, never re-grepped) — not `[src:]`.
- **`[src:]` requires a quoted string in `"..."`.** A citation like `[src: file.cs:17-22]` with a
  line range but no quote parses as *opened but unparseable*, which fails the gate exactly like a
  wrong quote would. If there's no single verbatim line to quote (e.g. citing a whole code block
  or range), use `[live: ...]` instead — it only needs non-empty content, no quote.
- **Never write the literal marker syntax as prose**, especially in a change-log entry describing
  a citation fix (e.g. "converted this from `[src:]` to `[live:]`"). The scanner can't tell that
  apart from a real marker and will count it, then fail to parse it. Describe the marker types in
  words ("a source-style marker", "a live-style marker") instead of writing the bracket syntax
  itself outside of an actual citation.
- **Keep every marker on one line, with no nested backticks inside it.** A marker split across
  lines or containing its own `` ` `` pairs won't match the scanner's single-line regex and will
  also count as opened-but-unparseable.

## Deferred work: two rules, two different times

**At planning time (this skill, now):** deferred work stays banned. Every task that appears in the
plan must be fully specified before execution starts; a task is either written completely or not
written yet.

**During execution (later, not this skill):** an agent partway through a task may discover it needs
to defer some piece it already started. That is the build-side gate's job, not this one — the
gate's `## DEFERRED` heading exemption is what a halted task uses to exit cleanly. This rule does
not override that one; they govern different moments, and a halted task with no exit is the failure
both exist to prevent.

## Replan protocol

Record every amendment to the plan as it happens, in a change log at the document's end, with no
exception. An amendment that changes a contract already approved (a signature, an invariant, an
acceptance criterion) is logged as an Amendment and the work proceeds on the best goal given the
broader objectives. Clarifying, splitting, or reordering unapproved steps is recorded and the plan
continues.

For more than a couple of edits to a long plan, write them as a JSON list of `{"old", "new"}` pairs
and run `py -I scripts/apply_edits.py <plan> <edits.json>`. Each `old` must match exactly once, and
one failed edit leaves the plan unchanged.

## Check before handoff

Check the saved document against this list and fix every miss before showing it to the user. This is
the author's own check for completeness. It does not replace an independent review.

- Every type, function and file a task names is defined in the document or exists in the codebase.
- `contract_lint.py` reports no interface drift.
- Every task that changes code has **Files**, **Interface**, **Error cases** and checkable criteria.
- The file map covers everything the tasks create, including project setup, copied third-party
  code, and tests that enforce a contract across files.
- No criterion needs something a later task builds, or live data the task is not allowed to use.
- When a task adds a value to a union or enum, search for code that must cover every value
  (`satisfies Record<`, exhaustive switches, lookup tables keyed by the union, tests that enumerate
  it) and put those files in that task's **Files**. Missing one leaves the task unable to compile.
- Every verify task that compares old against new, or proves on live data, has a declaration in
  `## Comparisons`.
- No declared comparison is meant-to-differ against the old build.

State in the handoff that the check was run and what it changed. Call the document a contract, not
a plan, when talking to the user.

## Execution handoff

The contract is reviewed and approved first (rule `pipeline-order`). In a Workshop project
(`canvas status` succeeds), then hand off with `canvas load <contract>`; the master builds from the
frontier.

Elsewhere, offer two execution choices: subagent-driven
(fresh subagent per task, two-stage review) or inline (batch execution with checkpoints). Name
both and let the caller pick. If dispatched with no one able to answer, default to subagent-driven
and say that's the default taken, rather than pausing for a choice nobody can make.

Routes for subagent-driven execution (`~/.claude/CLAUDE.md` "Model choice"): a single-ticket build or
fix runs on Opus at low, re-run at high on failure; a multi-ticket lane and each per-ticket review
run on Opus at medium.
