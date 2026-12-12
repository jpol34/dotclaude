# plan-review — reference

Read this when a directive in `SKILL.md` seems arbitrary and you want the citation or reasoning
behind it. `SKILL.md` carries everything required to execute.

## Directive inventory (characterization, Plan A Task 2)

Numbered against `SKILL.md` as it stood after Task 1's corrections, before the split. Every item
here appears in the post-split `SKILL.md`; none were dropped.

1. Establish prior decisions, scope authorization, and mode from what the caller gave you and the
   plan itself; state a genuine gap under NEEDS INPUT rather than inventing a baseline.
2. Do not relitigate settled decisions; challenge one only under a separate heading, with evidence.
3. Judge scope findings by sequencing/consumer, not by "this exceeds the ask."
4. `apply` mode: edit the plan, fold in suggestions, give the verdict; do not stop to ask except for
   a blocker only the user can resolve.
5. `report-only` mode: report findings only, leave the plan file untouched.
6. Run three active-operation passes instead of a checklist: execute literally, verify claims
   against code, try to break it (failure mode and rollback).
7. Sweep a criteria backstop after the three passes: reuse, missing pieces, open decisions,
   reversibility, dead/redundant code, success verification.
8. Before reporting a finding, try to refute it first; drop it if the refutation holds.
9. Watch for sycophancy (accepting an asserted "this is safe because X" without checking X) and
   invented precision (citing a line/function/behaviour not actually read).
10. Every finding needs a concrete fix; report compactly.
11. Output in the fixed BLOCKERS / SUGGESTIONS / VERIFIED CLAIMS / FALSE CLAIMS / UNVERIFIABLE /
    VERDICT structure. In `apply` mode, lead with what changed, then the verdict.
12. Reviewing a set of plans: dependency order, not parallel; apply fixes between waves; give each
    reviewer the index/overview so cross-plan coverage isn't double-reported as missing.

## Why these directives exist

- **Why establish inputs instead of asking (item 1).** `[G17]` A caller-absent review produces
  "confident noise" — findings with no baseline to judge severity against. But a directive that
  blocks on asking the user is not headless-safe; a background workflow dispatching this skill
  cannot field a question. NEEDS INPUT states the gap in the output instead of pausing for it.
- **Why three active-operation passes instead of a checklist (item 6).** `[doc: research doc 3A1]`
  A checklist tells a reviewer what to look at, not how, and reviewers skim checklists. "Execute it
  literally," "verify its claims," and "break it" are operations you perform against the plan, not
  questions you answer about it — the mechanism that actually surfaces defects.
  - Pass 2 (verify claims) is called out as highest-value: it tells the caller exactly what no
    longer needs re-checking, and a plan resting on one false premise usually rests on several.
  - Pass 3 ("Break it") existed already, but *why* it matters: assuming success and asking "how
    would anyone confirm that without trusting the plan's own claims" catches success criteria that
    quietly delegate verification back to the plan's own say-so.
- **Why schedule removal in the criteria backstop (item 7, dead/redundant code).** There is no
  cleanup pass coming after a plan ships — if the plan does not schedule removal of what it makes
  dead or redundant, nothing will.
- **Why refute before reporting (item 8), with the citation corrected.** `[doc:
  https://arxiv.org/html/2604.19049v1]` LLM reviewers optimise for plausibility over correctness.
  The original claim here ("cases exist of 80+ agents unanimously endorsing defects that did not
  exist") was reported as if reviewer agreement alone proved the point; what the source actually
  shows is narrower and more useful: a test ran 80+ agents including dedicated adversarial
  reviewers tasked with refuting the finding, and they unanimously endorsed a defect that did not
  exist — until an explicit refutation step, not reviewer count, killed it. The lesson is that
  agreement is not evidence and an isolated refutation pass is what actually works, not that more
  reviewers helps.
- **Why invented precision is worse than an honest gap (item 9).** "I could not verify this" is a
  useful, actionable finding. A fabricated file:line citation is not — it reads as settled when it
  isn't, and costs the caller a false sense of coverage.
- **Why dependency-ordered review for plan sets (item 12).** A finding in an upstream plan can
  invalidate a downstream plan's assumptions; reviewing all plans in parallel means every
  downstream review is done against a possibly-wrong upstream. Giving each reviewer the overview
  document prevents a gap that a neighboring plan already covers from being double-reported.

## Task 4 additions

- **Isolated-pass refutation, replacing self-addressed refutation (item 8).** `[doc:
  https://arxiv.org/abs/2609.15887]` `[G10]` The original instruction ("state the strongest case
  that the plan is right and you are wrong") asks the same reasoning chain that generated a
  finding to also refute it — that chain inherits its own blind spots, so a refutation it performs
  is not independent scrutiny. Stripping the finding to a bare claim with no attached
  justification and refuting that bare claim, as if someone else had written it, is the isolated
  form. This single sentence also carries the same-family-bias correction: a same-chain refutation
  doesn't count as independent, full stop, regardless of how the refutation is phrased.
- **Demote, never delete, a refuted finding.** `[G10]` A finding whose refutation holds is still
  information the caller might want — demoting it to SUGGESTIONS preserves that, where deleting it
  would silently discard a judgment call a human might make differently.
- **Sequential scoped lenses (new section).** `[G10]` Four lenses — security/blast-radius,
  data/migration, operability/rollback, interface contract — run one at a time, each naming what
  it ignores. Run sequentially rather than blended so a finding lands under exactly one lens: a
  blended single pass tends to produce findings that mix concerns (e.g. "this migration is risky
  AND hard to roll back AND breaks an API") that are harder to act on individually than three
  separate, cleanly-scoped findings would be.
- **Failure scenario or quoted contradiction required for BLOCKER.** `[G10]` Without this, "I feel
  uneasy about this" and "this definitely breaks under concurrent writes" are both reportable as
  BLOCKER with equal weight. Requiring a concrete scenario or a quote forces the distinction between
  a hunch and a finding. **No third severity level, no confidence field** — cut deliberately, same
  reasoning as research's evidence-class choice: more categories invite the agent to hedge into a
  middle tier instead of committing to BLOCKER or SUGGESTIONS.
- **`disallowed-tools` was NOT added to frontmatter, despite C2 naming plan-review explicitly.**
  This is a deviation from the plan, recorded because it would otherwise look like an oversight.
  `apply` mode's entire function is editing the plan file — a skill-level `disallowed-tools: Edit,
  Write` is not conditional on mode and would silently break `apply` mode's core behavior while
  only `report-only` mode needs the restriction. C2's own conditional fallback (documentation +
  prompt directive) is satisfied instead by an explicit prompt-level directive scoped to
  `report-only` mode specifically: "Do not call Edit or Write in this mode." This is the same class
  of plan-vs-reality mismatch Task 5 was already flagged to resolve for `grade-change`'s "report
  the verdict only" contradiction — this one simply wasn't named in the plan text.

## Independent reviewers

- **Why the author's session cannot review.** It already believes the reasoning behind the plan, so
  it reads the intent into gaps that a fresh reader would stop at. Refuting a bare claim (item 8)
  limits this for one finding, but cannot surface a gap the author never notices.
- **Why forks do not qualify.** A fork carries the full conversation, including every assumption
  the plan was built on.
- **Why reviewers are not told of suspected weak spots.** A reviewer handed a hypothesis tends to
  confirm it and look less hard elsewhere.
- **Why three lead areas instead of three identical reviews.** Agreement between reviewers is not
  evidence. Different lead areas buy coverage, and the coordinator checks each finding on its own.
- **Why reviewers do not dispatch others.** It would recurse, and exceed the concurrency budget.
