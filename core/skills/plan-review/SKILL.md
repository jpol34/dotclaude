---
name: plan-review
description: Use when reviewing an implementation plan before approving execution — simulates execution, verifies the plan's factual claims against code, and reports blockers with concrete fixes
---

# Plan Review

Critique an implementation plan before execution. Run after contract, before approving.

See `reference.md` for why each directive below is shaped this way and the citation behind it.

## Who reviews

Reviewers are fresh subagents with no access to the conversation that produced the plan (rule
`pipeline-order`). A fork does not qualify, because it inherits that conversation.

**If you were dispatched as a reviewer**, skip this section. Do the review yourself in `report-only`
mode and do not dispatch anyone.

**Otherwise you are the coordinator:**

1. Dispatch three reviewers in parallel, or fewer if the machine's concurrency limit is lower. Use
   the `plan-critic` agent where it exists. Each reads the whole plan and leads on one part:
   - **Executability:** pass 1 (execute it literally) and the interface contract lens.
   - **Truth:** pass 2 (verify its claims) and the criteria backstop.
   - **Failure:** pass 3 (break it) and the security, data and operability lenses.

   Routes (see `~/.claude/CLAUDE.md` "Model choice"): round-1 reviewers and any fresh reviewer of an
   interface change run on Opus at medium, which is what `plan-critic` carries. Scoped round-2+
   re-checks and the applier run on Sonnet at medium; pass `model: sonnet` and `effort: medium`.
2. Give each one only: the plan's path, the decision record's path, what the user approved, where
   the relevant code or sources are, its lead area, and this file's path to follow. Never include
   your reasoning, your own findings, suspected weak spots, or another reviewer's output.
3. As each report lands, check its findings against the code or source yourself, and list any you
   reject with the evidence, following `receiving-code-review`. Leave the plan unchanged until every
   reviewer has reported: they all read one version, and two fixes for the same passage are settled
   together.
4. In `apply` mode, make the fixes. If a fix changes an interface, an invariant or an acceptance
   criterion, have one new reviewer who has not seen the earlier findings review the result.
   - **Hand the edits to an applier.** For a long plan, give one agent the verified findings list
     (finding, where, fix) and have it make the edits and append the change-log entry. Keep the
     plan text out of your own context: check its work by grepping the changed passages.
   - **Scope later rounds to the change.** From round 3 on, save the plan before applying fixes and
     give the reviewer that earlier copy's path and the round's change-log entry. Its job is what
     changed, plus every other place that uses or depends on what changed. It doesn't re-read the
     rest of the plan from scratch.
   - **Weigh a fourth round** (rule `decide-and-log`) on the blocker count for each round and on
     whether the last round's blockers were structural or leftovers from earlier fixes. The
     alternative is to move on to building with code review.

**In a Workshop project** (`canvas status` succeeds), each critic is a task, added with
`canvas add <id> --kind plan-review --title "<lead area>"`. Round-1 critics are dispatched with the
fields `canvas brief <id> --role critic --variant default` prints, and critics of later rounds with
`--variant later`. The critics running at once are at most three and at most the free slots; the
rest wait in the frontier. When a critic's report is in, `canvas done <id> --output <report path>`
closes its task. The decision on a fourth round is logged with
`canvas decide open <contract>-review-round-4 --question "<the question>" --recommend "<recommendation>"`,
with the blocker counts in the question, and goes ahead at once as defaulted (`canvas decide default`),
since it is not one of the user's limits.

If no independent reviewer can be dispatched, say so and stop at NEEDS INPUT. Never present a
self-review as a review.

## Inputs to establish first

Establish these from what the caller gave you and from the plan itself. Where one is genuinely absent, state the gap under NEEDS INPUT rather than reviewing against an invented baseline — reviewing without them produces confident noise.

- **Prior decisions.** Choices already settled with the user. **Do not relitigate them.** If one looks genuinely wrong, put it under a separate "Questioning a settled decision" heading with evidence, and move on.
- **Scope authorization.** What the user actually approved. "This exceeds the ask" is the easiest finding to generate and the easiest to get wrong: when the user authorized broad refactoring, the valid form is "this is not sequenced before what needs it" or "this has no downstream consumer."
- **Mode.** `apply` (default) or `report-only`. See below.

## Mode

**`apply`** — the coordinator's mode, never a reviewer's. Once every reviewer has reported, edit the plan to fix blockers and fold in suggestions, then give the verdict. Do not stop to ask. Pause only for a blocker needing information only the user has (a missing credential, an ambiguous business requirement), and only for that question.

**`report-only`** — used when an orchestrator holds the pen, or when several reviews run concurrently against related files. **Do not call Edit or Write in this mode — report findings only, leave the plan file untouched.** Concurrent writes clobber each other, and an orchestrator with cross-plan context can tell a real defect from a reviewer missing context. Give concrete fixes the caller can apply.

## How to read the plan

Do these three active-operation passes instead of a checklist.

**1. Execute it literally.** Walk every step in order as if you had no context beyond the plan. Stop at the first point where you would have to invent something: a function signature not given, a file path that may not exist, a "handle errors appropriately", a test with no body, a command whose output you cannot predict. Each stop is a defect.

**2. Verify its claims.** A plan asserts facts about the codebase: line numbers, function names, current behaviour, what a config does. **Check them against the actual code.** Report each as verified, false, or unverifiable. Where a step asks the user to change something in an app or account, check that the plan shows its current state (the thing exists there, it is signed in), or marks it `[assumed]` and starts the step by looking.

**3. Break it.** Assume it shipped and something went wrong. Which step caused it? Walk the rollback and find where it does not fully undo. Then assume it shipped fine: how would anyone actually confirm that, without trusting the plan's own claims? **When that confirmation can't be done live** (no second test identity, no running environment, no fixture for the state in question), the fallback is not to record an `UNVERIFIABLE` and move on — it is to trace the complete static path from the real entry point a user or caller actually exercises (the page, the button, the request handler) down to the mechanism the plan's Contract depends on. Do this even though — especially because — it means reading files the plan's own file list never mentioned: a plan's named files are the most likely place its author's blind spot lives, precisely because the plan already narrowed attention there.

## Criteria backstop

After the three passes, sweep for what they missed:

- **Reuse** — does it reinvent something the codebase already does?
- **Missing pieces** — skipped tests, migrations, error handling, rollback.
- **Open decisions** — any TBD, unanswered question, or "option A or B?" left in the plan. Resolve each with a concrete recommendation. Do not leave them for execution to discover.
- **Reversibility** — name the hardest step to reverse. Flag it if sequencing puts it early.
- **Dead and redundant code** — does this plan make existing code dead, redundant, or half-finished? Stubs, compatibility shims, flagged branches, parallel implementations. The plan must schedule removal of whatever it obsoletes.
- **Success verification** — if absent, supply it.
- **Undeclared comparisons**: a comparison against the current version or a proof run with no
  `## Comparisons` declaration, or one whose declaration names no decision, is a finding.

## Scoped lenses

Run these four in sequence, not blended into one pass. Each is scoped to what it ignores so a
finding lands under one lens, not three at once:

1. **Security and blast radius.** Who or what is affected if this goes wrong — auth, tenant
   isolation, data exposure, blast radius beyond the touched service. Ignore style and naming.
2. **Data and migration.** Schema changes, backward compatibility, migration safety, whether old
   and new code paths can coexist during rollout. Ignore unrelated business logic.
3. **Operability and rollback.** Observability for the new behaviour, the rollback path, what
   pages someone when this breaks. Ignore feature completeness.
4. **Interface contract.** Compatibility with existing callers — signatures, return shapes, API
   contracts. Every new value of a union or enum reaches every place that must cover all values.
   Ignore internal implementation style.

## Before a finding becomes a BLOCKER

Strip the finding down to the bare claim, with no justification attached, and try to refute that
bare claim as if someone else had written it — not the reasoning chain that produced it. A
refutation run by the same reasoning chain that generated the claim inherits its blind spots and
is not independent scrutiny.

If the refutation holds, demote the finding to SUGGESTIONS. Never delete a refuted finding
outright — a demoted finding is still information the caller may want.

A BLOCKER additionally requires a concrete failure scenario (what breaks, under what input or
state) or a quoted contradiction between the plan and the code. A finding with neither is at most
a SUGGESTION.

Reviewer agreement is **not** evidence — a second opinion that read the same plan is not independent confirmation. See `reference.md` for why.

Two specific traps:

- **Sycophancy.** When a plan asserts "this is safe because X", the pull is to accept X. Check X.
- **Invented precision.** Do not report a line number, function name, or behaviour you did not read. "I could not verify this" is a useful finding.

## Output

Every finding needs a concrete fix. A finding the caller cannot act on is a complaint. Report compactly: three real blockers beat three blockers and nine observations.

```
## BLOCKERS
Numbered. What is wrong · where in the plan · why it breaks · the fix.

## SUGGESTIONS
Same shape, non-blocking.

## VERIFIED CLAIMS
Plan claims checked against code and found correct. Be specific.

## FALSE CLAIMS
Plan claims the code contradicts, with evidence.

## UNVERIFIABLE
Claims you could not check, and what would settle them.

## VERDICT
APPROVED / NEEDS CHANGES / NEEDS INPUT, one paragraph.
```

In `apply` mode, lead with what you changed, then the verdict. Name how many independent reviewers
reported, and list the findings you rejected and why.

## Reviewing a set of plans

Review in **dependency order**, not in parallel, because a finding in an upstream plan changes the downstream ones. Apply fixes between waves so each reviewer sees corrected upstream plans. Run concurrently only within a dependency level.

Give each reviewer the index or overview document, so a gap that a neighbouring plan already covers is not reported as missing.
