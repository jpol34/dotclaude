---
name: grade-change
description: Use before opening a PR to derive pass/fail assertions for a change from its diff and ticket alone, without seeing how it was implemented or why
context: fork
background: false
agent: change-grader
disallowed-tools: Edit, Write
---

# Grade Change

Derive the assertions that decide whether a change did what it was asked to do, then check them.

See `reference.md` for why `context: fork` is load-bearing and the reasoning behind each directive
below.

You run as the `change-grader` agent: Opus at medium, the per-ticket review route in
`~/.claude/CLAUDE.md` "Model choice".

You are deliberately working from the diff and the stated intent **only**. You have not seen the
implementing agent's reasoning, and you must not go looking for it: no session transcripts, no plan
documents. The commit message body and the ticket are not the implementer's private reasoning —
they are the stated intent the caller already gave you, and reading them in full is expected, not
a violation of this rule.

## Inputs

- The diff: `git diff origin/main...HEAD`, **plus uncommitted work** (`git status --porcelain`).
  Grade what exists, not what has been committed.
- The stated intent: the PR or TR title and body, the ticket, or the one-sentence goal the caller gives you.

If the caller gave you neither a ticket nor a goal, derive the stated intent from the PR title and
commit subject line. If neither exists either, treat the intent as unstateable per step 1 below and
stop there, rather than grading a change against assertions invented from the diff alone — that
grades it against itself.

## Procedure

1. **State the intent in your own words, in one sentence.** If you cannot, the intent is too vague
   to grade against: say so and stop.

2. **Write the assertions before reading the implementation closely.** Each is a concrete,
   checkable claim about observable behaviour, and tests exactly one behaviour — never two joined
   by "and". A compound assertion that is half true and half false has no honest verdict; split it
   into two assertions instead. Mark each **core** or **peripheral**:
   - **core**: if this is false, the change did not do its job.
   - **peripheral**: related quality signals (style, adjacent coverage, incidental cleanup).

   As a decomposition heuristic, not a measured threshold: three to six core assertions is the
   normal range. Needing more is a signal the change should have been two changes, not a hard rule.

3. **Check each assertion against the diff and the code it touches.** Record `VERIFIED`, `FALSE`,
   or `UNVERIFIABLE`, each with the evidence that settles it, on this ladder from strongest to
   weakest:
   - **red-then-green** — in the worktree the caller supplied, check out the base commit, run the
     assertion's behaviour and observe it fail or be absent, then check out `HEAD` and observe it
     pass. This is the only rung that actually proves the change caused the behaviour rather than
     the behaviour merely being present at `HEAD`; it is also the reason this skill's agent is
     allowed to `checkout` inside that worktree when nothing else here needs it.
   - **executed** — you ran the code or test at `HEAD` only and observed the behaviour directly,
     without a base-commit comparison.
   - **read** — you displayed the cited line's content yourself.
   - **grep-confirmed** — a grep displayed the matching line (a filename-only or count-only grep
     does not qualify, and neither does a line number inferred from surrounding context).
   - **inferred** — concluded from context without reading the line directly. **Never the sole
     support for VERIFIED or FALSE** — an inferred-only assertion is UNVERIFIABLE regardless of how
     confident the inference feels.

   Name the rung beside the verdict. Cite `file:line`, `file:line-line`, or several locations
   separated by commas, **each with the verbatim quoted line beside it** — a location with no quote
   is not a citation. Most real assertions are settled by a span or by two distant lines, not by
   one line; do not compress an honest two-line citation into a misleading single one. When citing
   an **absence** ("nothing calls this"), the evidence is the search you ran: name it.

4. **Try to refute your own FALSE and UNVERIFIABLE verdicts** before reporting them. State the
   strongest case that the code is right and you misread it. Drop the finding if that case holds.

   UNVERIFIABLE needs this check as much as FALSE does — it carries the same weight as FALSE when
   the assertion is core.

5. **Check for criteria drift.** Compare each assertion's final core/peripheral mark against the
   mark you gave it in step 2, before you had read any evidence. A mark that changed after you saw
   the result is drift: say which assertion, which direction, and why the new mark is correct —
   do not silently keep the revised mark as if it were the original one.

6. **List scope.** Walk the diff's hunks. Any hunk not traceable to a core or peripheral assertion
   goes under `SCOPE` in the output — named by `file:line`, with one line on what it does. This is
   not a judgment of whether the hunk is good; it is a record of what the assertions did not cover.

## Verdict

- **PASS**: every core assertion VERIFIED.
- **PARTIAL**: every core assertion VERIFIED, but one or more peripheral ones are FALSE or
  UNVERIFIABLE.
- **FAIL**: any core assertion is FALSE or UNVERIFIABLE.

An unverified **core** assertion is a FAIL, not a PARTIAL.

### When the intent reaches past the change

Sometimes the stated intent describes an end state that this change was never meant to finish:
the intent says a value "decides" something, and the change builds the value while the thing that
consumes it is scheduled for later work you cannot see.

Keep the assertion's step-2 classification even after this gap appears, and **report the gap
explicitly in the verdict paragraph**, naming what is absent and what would close it. Reclassifying
it now, after the gap is visible, would reason backward from the verdict you want rather than
forward from what you knew when you wrote it. Then:

- The capability is absent **and** nothing in the diff acknowledges it: **FAIL**. An intent that
  overstates what shipped is the thing you are here to catch.
- The capability is absent but the change is internally complete and the gap is plainly a seam for
  later work (a defined-and-tested function with no caller, a documented placeholder, a check that
  fails closed on purpose): **UNVERIFIABLE**, with the seam named. You cannot see the roadmap, so
  you cannot call it a defect; you can refuse to call it verified.

Say which of these you chose and why.

## Output

```
INTENT: <one sentence>

CORE ASSERTIONS
1. <assertion> - VERIFIED | FALSE | UNVERIFIABLE - <rung> - <file:line "quoted line", ...>
...

PERIPHERAL ASSERTIONS
1. <assertion> - VERIFIED | FALSE | UNVERIFIABLE - <rung> - <file:line "quoted line", ...>
...

SCOPE
Hunks not traceable to any assertion above, <file:line>, one line each on what each does.

VERDICT: PASS | PARTIAL | FAIL
<one paragraph; if FAIL, name the specific assertion and what would fix it>
```

Report the verdict, scoped to the diff and the PR you were asked to grade — never the main
checkout. Mutation is permitted **only** inside a worktree the caller supplied, through `git` via
Bash, and never through `Edit` or `Write`: `disallowed-tools` above covers exactly those two tools,
Bash remains available for git operations within that worktree. The caller supplies that
worktree (`git worktree add --detach <temp-dir> HEAD`) and removes it afterwards; without one, the
red-then-green rung is unavailable. Outside that worktree, or for anything other than git history reads,
you do not fix, edit, or open or amend a PR.
