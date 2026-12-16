# grade-change — reference

Read this when a directive in `SKILL.md` seems arbitrary and you want the citation or reasoning
behind it. `SKILL.md` carries everything required to execute.

## Directive inventory (characterization, Plan A Task 2)

Numbered against `SKILL.md` as it stood after Task 1's corrections, before the split. Every item
here appears in the post-split `SKILL.md`; none were dropped.

1. Work only from the diff and the stated intent. Never look for the implementer's reasoning: no
   session transcripts, no plan documents, no commit rationale beyond the one-line subject.
2. Inputs are `git diff origin/main...HEAD` plus uncommitted work (`git status --porcelain`) — grade
   what exists, not just what's committed.
3. Stated intent is the TR/PR title and body, the ticket, or the caller's one-sentence goal. If
   none exists, derive from PR title/commit subject; if that's absent too, fall through to the
   "too vague, say so and stop" path.
4. State the intent in one sentence; stop if you cannot.
5. Write assertions before reading the implementation closely; mark each core or peripheral.
   Three to six core assertions is the normal decomposition range.
6. Check each assertion: VERIFIED / FALSE / UNVERIFIABLE, cited by `file:line` or `file:line-line`.
7. Never cite a line you did not read — "read" means displaying its content. A grep hit that
   printed the matching line counts; a filename-only or count-only grep does not; neither does an
   inferred line number. Cite the search itself when the evidence is an absence.
8. Try to refute your own FALSE/UNVERIFIABLE verdicts before reporting; drop the finding if the
   refutation holds. UNVERIFIABLE needs this check as much as FALSE.
9. Verdict: PASS (all core VERIFIED), PARTIAL (core VERIFIED, peripheral FALSE/UNVERIFIABLE), FAIL
   (any core FALSE or UNVERIFIABLE). An unverified core assertion is FAIL, not PARTIAL.
10. When intent reaches past the change: keep the assertion's original classification, report the
    gap explicitly in the verdict. FAIL if nothing in the diff acknowledges the gap; UNVERIFIABLE
    if the change is internally complete and the gap is plainly a seam for later work. Say which,
    and why.
11. Output in the fixed INTENT / CORE ASSERTIONS / PERIPHERAL ASSERTIONS / VERDICT structure.
12. Report the verdict only, scoped to the main checkout and the PR — see Task 5 for where mutation
    is permitted.

## Why these directives exist

- **Why `context: fork` and `background: false` (frontmatter, not numbered above).** `context:
  fork` is load-bearing, not a performance choice: this skill's entire value is that the grader
  never sees the implementer's reasoning. A prose instruction telling an agent to ignore what it
  already knows does not work — the agent that wrote the code carries that context into the
  grading regardless of what it's told. Forking gives the isolation structurally instead of
  relying on the model to self-censor. `background: false` because the caller needs the verdict in
  hand to decide whether to open a PR; forked skills otherwise default to running in the
  background, which would make the caller wait on a result it can't see.
- **Why the blinding rule (item 1).** If the implementer's reasoning would change your assertions,
  the assertions are measuring the wrong thing — they'd be grading "did this match what the author
  intended" rather than "did this do what was asked," and those two can diverge silently.
- **Why grade uncommitted work too (item 2).** A gate that inspects the working tree and a grader
  that inspects only commits disagree about what "the change" is — and the gap between them is
  exactly where an unfinished edit hides from review.
- **Why 3-6 core assertions is a heuristic, not a rule (item 5).** `[G-correction]` The original
  phrasing ("Aim for three to six core assertions") read as an empirical finding. It is an
  authoring judgment about decomposition: needing many more core assertions than that is a signal
  the change bundles two changes, not a measured threshold with evidence behind the specific
  numbers 3 and 6.
- **Why UNVERIFIABLE gets the same refutation scrutiny as FALSE (item 8).** UNVERIFIABLE is the
  verdict most likely to be a failure of your own reading rather than an actual defect in the code,
  and under the verdict rule (item 9) it carries the same weight as FALSE when the assertion is
  core — so under-scrutinizing it is the cheaper mistake to make and the more costly one to ship.
- **Why FAIL beats PARTIAL for an unverified core assertion (item 9).** A thin or absent spec
  reading as a passing grade is exactly the failure mode this skill exists to prevent. Peripheral
  noise can still land on PARTIAL so unrelated environment flakiness doesn't block a correct
  change — the asymmetry is deliberate.
- **Why keep the pre-existing classification when intent outruns the change (item 10).** The
  classification happened in step 2, before the gap was visible. Reclassifying after you've seen
  the gap reasons backward from the verdict you want, not forward from what you knew when you
  wrote the assertion. Silently picking FAIL or UNVERIFIABLE without saying which and why tells the
  reader nothing they can act on.

## Task 5 additions

- **`change-grader` agent, not `quality-reviewer` or `spec-reviewer`.** `[G22a]` Both of those
  agents permanently forbid `checkout`/`restore`/`reset` because they are usually pointed at
  someone else's in-progress working directory, where those commands could destroy uncommitted
  work they can't see. `change-grader` is handed a worktree created specifically for grading, so
  that risk doesn't apply to it — but reusing one of the existing agents and carving out an
  exception in prose would weaken a guarantee the other two depend on for everyone who dispatches
  them. A dedicated agent keeps the exception structural and scoped to exactly one caller.
- **Resolving the self-contradiction (frontmatter `agent`, `disallowed-tools`, and the closing
  paragraph).** `[G22]` The skill used to end "Report the verdict only. Do not fix anything, do
  not edit the diff, and do not open or amend a PR" — stated with no scope, which collided head-on
  with the evidence ladder's own worktree-mutation allowance once that allowance existed. The fix
  scopes the prohibition explicitly: no mutation outside the caller-supplied worktree, no mutation
  of the main checkout or the PR, ever — but inside that worktree, git operations through Bash are
  how `change-grader` is expected to work (e.g., to check out a specific commit to compare
  behaviour). `disallowed-tools: Edit, Write` is the actual enforcement; Bash was never on that
  list and remains available. Models flag an unscoped contradiction like the original wording at
  most 2.92% of the time `[doc: research doc 5B4]` — leaving it unscoped was not a safe bet.
- **Plan C supplies the worktree; Plan A only states the requirement.** The skill names where
  mutation is permitted, but creating that worktree and handing its path to the grader is wiring
  work that belongs to Plan C, not to this skill's own contract.
- **Splitting the blinding rule (commit body and ticket in, transcripts and plan docs out).**
  `[G12]` The original rule excluded "commit-message rationale beyond the one-line subject," which
  accidentally excluded the ticket and the full commit body too — both of which are the *stated
  intent itself*, not the implementer's private reasoning about how they got there. Session
  transcripts and plan documents are the actual blinding target: those carry the implementer's
  reasoning, which is exactly what this skill must not see.
- **Evidence ladder with a named rung per assertion (item 7 above).** `[G6]` `[doc: research doc,
  "Decisions — grilled and settled", grade-change paragraph]` The pre-existing rule already
  distinguished "read" from "grep-confirmed" from "inferred" in prose, but didn't require recording
  which one grounded a given verdict. The top rung, **red-then-green**, is the actual reason
  `change-grader` needs worktree checkout at all: checking out the base commit, confirming the
  assertion's behaviour fails or is absent there, then checking out `HEAD` and confirming it passes
  is what proves the change caused the behaviour, rather than the behaviour merely existing at
  `HEAD` for an unrelated reason. Without that rung, the worktree-mutation permission this skill
  was given in Task 5 would have no use inside the procedure that actually asks for it. Naming the
  rung explicitly makes a VERIFIED assertion auditable: a reader can tell whether it rests on a
  before/after comparison, an execution at HEAD only, a displayed line, or an inference, and an
  inferred-only assertion is barred from VERIFIED/FALSE by name, not by hoping the grader remembers
  the distinction under time pressure.
- **Verbatim quote required beside every citation.** `[G4]` This is the prerequisite Plan B's
  grading-quality checks depend on: a `file:line` with no quoted content beside it cannot be
  mechanically checked against the file by anything downstream, including a human skimming the
  output. This mirrors `plan-review`'s existing "invented precision" trap and `grade-change`'s own
  pre-existing "never cite a line you did not read" rule — it was previously enforced in spirit but
  not in the required output shape.
- **Criteria-drift pass (item 5, new).** `[G12]` Classifying an assertion core-or-peripheral in
  step 2, before reading evidence, and then silently re-classifying it after the evidence comes in
  is the same reasoning-backward failure mode the "when intent reaches past the change" section
  already guards against for a different trigger (an unfinished capability). The drift pass is the
  general case: any time a classification changes after the grader has seen the result, that
  change has to be named, not absorbed silently into the final output.
- **SCOPE section (item 6, new).** `[G12]` Assertions are derived from the stated intent, not from
  the diff — so a diff can contain hunks the assertions never touch. Without a SCOPE section, those
  hunks are invisible to the verdict; the grader can PASS a change that also quietly did something
  nobody asked it to do. SCOPE does not change the verdict; it records what fell outside the
  assertions so a human reviewing the grade can decide whether that matters.
- **Ban on compound assertions.** `[G12]` An assertion joined by "and" can be half-true and
  half-false with no single correct verdict for it. Splitting at step 2 forces the grader to commit
  to a verdict per behaviour rather than averaging two different outcomes into one ambiguous mark.
