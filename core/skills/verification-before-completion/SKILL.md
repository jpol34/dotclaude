---
name: verification-before-completion
description: Use when about to claim work is complete, fixed or passing, before committing, opening a PR or moving to the next task, and when a subagent reports that its work succeeded. Requires running the verification and reading its output before any success claim.
---

# Verification Before Completion

**Core principle:** evidence before claims, always.

Breaking the letter of this rule breaks its spirit too.

## The Iron Law

```
NO COMPLETION CLAIMS WITHOUT FRESH VERIFICATION EVIDENCE
```

If you have not run the verification command in this message, you cannot claim it passes.

## The Gate

```
BEFORE claiming any status or expressing satisfaction:

1. IDENTIFY: What command proves this claim?
2. RUN: Execute that command, fresh and to its end
3. READ: Full output, exit code, failure count
4. VERIFY: Does the output confirm the claim?
   - If NO: state the actual status with evidence
   - If YES: state the claim with evidence
5. ONLY THEN: make the claim

Skipping a step is guessing, and reporting a guess as fact is lying.
```

## Common Failures

| Claim | Requires | Not sufficient |
|-------|----------|----------------|
| Tests pass | Test command output: 0 failures | A previous run, "should pass" |
| Linter clean | Linter output: 0 errors | Partial check, extrapolation |
| Build succeeds | Build command: exit 0 | Linter passing, logs look good |
| Bug fixed | Original symptom re-tested: passes | Code changed, assumed fixed |
| Regression test works | Red-green cycle observed | Test passes once |
| Subagent completed | Diff or commit shows the change, test output you read | The agent's report of success |
| Requirements met | Line-by-line checklist against the plan | Tests passing |
| Deploy healthy | Live smoke test, logs, error rate | Platform says "deployed" |

## Checking a Subagent's Claimed Success

When you dispatch a builder (a Workshop builder, a fork, any worker) and it reports
"done", the report is a claim to verify. You check it yourself before accepting it, marking a
ticket done, merging, or telling Jordan.

1. **Find the change.** `git -C <worktree> log --oneline <base>..HEAD` and `git -C <worktree> status
   --short`. A commit hash in the report must exist on the branch it names.
2. **Read the diff.** `git -C <worktree> diff <base>...HEAD`. Confirm it touches what the task
   required and nothing unexpected. Uncommitted work counts as part of the result.
3. **See the test output.** Run the task's own tests in that worktree, or have `qa-runner` run
   them, and read the result. Leave the full suite to the project's gate where it has one. A pasted "all tests pass" with no output, or output from before the last
   edit, is not evidence.
4. **Check the claim against the task.** Each acceptance criterion maps to something in the diff or
   the test output. A criterion with nothing behind it is unmet.
5. **Report the actual state.** When the evidence disagrees with the report, the evidence wins.
   Say what the agent claimed and what you found.

Never accept a builder's report alone, however confident or detailed it reads.

## Red Flags: Stop

- Using "should", "probably", "seems to"
- Expressing satisfaction before verification ("Great!", "Perfect!", "Done!")
- About to commit, push or open a PR without verification
- Trusting a subagent's success report
- Relying on partial verification
- Thinking "just this once"
- Tired and wanting the work over
- Any wording that implies success without a verification run behind it

## Rationalizations

| Excuse | Reality |
|--------|---------|
| "Should work now" | Run the verification |
| "I'm confident" | Confidence is not evidence |
| "Just this once" | No exceptions |
| "Linter passed" | A linter does not compile |
| "Agent said success" | Verify independently |
| "I'm tired" | Exhaustion is no excuse |
| "Partial check is enough" | Partial proves nothing |
| "Different words, so the rule doesn't apply" | Spirit over letter |

## Key Patterns

**Tests:**
```
Right: [run test command] [see: 34/34 pass] "All tests pass"
Wrong: "Should pass now" / "Looks correct"
```

**Regression tests (red-green):**
```
Right: write, run (pass), revert fix, run (MUST FAIL), restore, run (pass)
Wrong: "I've written a regression test" with no red-green run
```

**Build:**
```
Right: [run build] [see: exit 0] "Build passes"
Wrong: "Linter passed" (a linter does not check compilation)
```

**Requirements:**
```
Right: re-read plan, make a checklist, verify each item, report gaps or completion
Wrong: "Tests pass, phase complete"
```

**Subagent delegation:**
```
Right: agent reports success, read diff or commit, read test output, report actual state
Wrong: trust the agent's report
```

## When to Apply

**Always before:**
- Any variation of a success or completion claim
- Any expression of satisfaction
- Any positive statement about the state of the work
- Committing, opening a PR, finishing a task
- Moving to the next task
- Accepting a subagent's result

**The rule covers:**
- Exact phrases
- Paraphrases and synonyms
- Implied success
- Any message suggesting the work is complete or correct

---

Adapted from [obra/superpowers](https://github.com/obra/superpowers/blob/main/skills/verification-before-completion/SKILL.md),
MIT License, Copyright (c) 2025 Jesse Vincent.
