# writing-contracts — reference

Read this for why this skill exists, what it deliberately does not carry over from the vendored
`writing-plans` skill it replaces at the dev-cycle call site, and what was cut and why.

## Why contracts instead of code

`[doc: research doc 2A1]` `[G2]` `writing-plans` requires "complete code in every step" — full
function bodies, exact commands, everything an implementer needs written out in advance. The
problem this creates is specific, not aesthetic: pre-written code goes stale the moment the
codebase it describes diverges from what the planner saw, and a stale code block that looks
authoritative beats observed reality more than 60% of the time when an implementer follows it
instead of checking. A contract — signature, invariants, error cases, acceptance criteria — states
what must be true without asserting the one way to make it true, so there is nothing in the plan
that can go stale in that specific way. The implementer still has to write real code; the plan just
stops pretending it already did.

## Why plan at all, if it doesn't need to be code

`[doc: research doc 2A1]` `[G2]` **State this plainly, because it is easy to over-claim:** planning
measured *negative* for strong models on SWE-Bench (−2.0pp accuracy, and a further −0.4pp in a
second condition) while cutting token cost roughly 30%. The segment is justified by **control and
cost**, not correctness — a plan lets a human check direction before the expensive part happens,
and it's cheaper than open-ended execution. It is not justified by the belief that planning makes
the resulting code more correct, and that belief should not be re-introduced as a reason for any
future change to this skill.

## Why the four task shapes replace the universal TDD mandate

`[doc: research doc, "Decisions — grilled and settled", new skill paragraph]` `[G3]` The vendored
skill writes every task as the same five-step TDD loop regardless of what the task actually is. Not
every task has a clear red/green signal: a refactor that must not change behaviour needs
characterization and a diff, not a new failing test; a task whose entire job is to check something
(a probe, a recount, a dry run) isn't testing new code at all; a docs task has no test to fail. Four
shapes — `TDD`, `characterize-then-refactor`, `verify`, `docs` — match the task to a procedure that
actually fits it, instead of forcing every task through a procedure built for exactly one of them.

## Why a 1-2 file, ~5 step cap, replacing "2-5 minutes per step"

`[doc: research doc 2B1]` A time estimate ("2-5 minutes") is not something a plan author can check
against anything; a files-touched budget is observable from the file map before a single step is
written. Capping at 1-2 files and roughly 5 steps forces the same granularity the time estimate was
reaching for, but in a unit the plan review step can actually verify.

## Why `[assumed]` is explicitly legal here

This reuses the project's own claim-provenance convention (`[src:]` / `[live:]` / `[doc:]` /
`[assumed]`) rather than inventing a parallel one. The reasoning is the same as that convention's
own: a guessed fact and a checked one feel identical while being written, so the marker has to be
cheap and non-punitive to write, or authors quietly stop marking rather than admit they didn't
check. `[assumed]` claims are a first-class, expected answer — never a failure to report.

## Why deferred work gets two separate rules instead of one

`[G7]` Plan B (the gate checks, a separate plan) introduced a `## DEFERRED` heading exemption so a
build-time agent can cleanly abandon a sub-piece of a task it already started. Read on its own,
"deferred work stays banned" (this skill, at planning time) looks like it contradicts that
exemption. It doesn't — they govern different moments. This skill's ban means a task should not be
*written* with a vague deferred piece inside it; the gate's exemption means a task, once *executing*,
can still legitimately hit something it needs to punt on. Stating only one of the two rules leaves
a halted mid-build task with no documented way out; stating both, and which applies when, is the
fix.

## What was cut from `writing-plans`, and why

- **"Complete code in every step."** Replaced by contracts, per "Why contracts instead of code"
  above. This is the single largest change this skill makes.
- **"2-5 minutes" per step.** Replaced by the files-touched budget, per the section above.
- **The universal TDD task structure.** Replaced by the four task shapes.
- **Nothing about scope-check, the file map, no-placeholders, or the self-review habit was cut** —
  those transferred because nothing in the research found them broken; only the code-bearing and
  single-shape assumptions were.

## What this skill does not attempt

`[G18]` No third severity level or confidence field anywhere in this skill's output shape — plan
review and grade-change already made this call for the same reason (an ignored middle tier), and a
planning skill introducing a different scale than the skills that consume its output would be its
own inconsistency.
