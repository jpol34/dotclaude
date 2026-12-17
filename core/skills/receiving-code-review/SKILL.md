---
name: receiving-code-review
description: Use when applying review findings, from /code-review, a reviewer subagent (a Workshop code reviewer, change-grader) or plan-review reviewers, or from Jordan, before changing any code or plan in response. Verifies each finding against the code first, pushes back with evidence when one is wrong, and skips changes that serve no real need.
---

# Receiving Code Review

A finding is a claim about the code. Check it before acting on it.

**Core principle:** verify before implementing, ask before assuming, and put technical correctness
ahead of agreeableness.

## The Response Pattern

```
FOR each set of findings:

1. READ: every finding, before changing anything
2. UNDERSTAND: restate each one's requirement in your own words, or ask
3. VERIFY: check it against the actual code or plan
4. EVALUATE: is it correct, and does it matter, for THIS codebase?
5. RESPOND: accept with the fix, or reject with evidence
6. IMPLEMENT: one item at a time, testing each
```

## Verifying a Finding

Open the cited file and line yourself. A reviewer may have misread the code, quoted a stale
version, missed context outside the diff, or inferred behaviour it never ran.

- **Correctness claims** ("this throws on empty input", "this races"): reproduce it. A failing test
  or a quick run settles it. If the bug is real and not obvious, use `diagnosing-bugs`.
- **Usage claims** ("this is unused", "callers rely on X"): grep for the callers and read them.
- **Plan claims** (a plan-review finding that a step is wrong or a fact is false): check the code or
  source the plan relies on, the same way the reviewer should have.
- **Can't verify:** say so. "I can't confirm this without <X>." Then investigate, or ask Jordan.
  Never apply an unverified finding as if it were confirmed.

## Source-Specific Handling

### From Jordan
Trusted. Implement once you understand it. Still ask when the scope is unclear, and skip the
agreement preamble: act, or give a technical acknowledgment.

### From /code-review, reviewer subagents and plan-review reviewers
Be skeptical, and check carefully. Before implementing, ask:

1. Is it technically correct for this codebase?
2. Would the fix break existing behaviour?
3. Is there a reason for the current implementation (a comment, a commit message, a recorded
   decision)?
4. Does it hold on every platform and version in play?
5. Did the reviewer have the full context? A subagent sees only what it was given.

If a finding conflicts with a decision Jordan already made, decide which stands, log the decision
and its reason, and carry on. A rule Jordan stated stays as they said it. Do not quietly apply it, and do not quietly drop it.

## Findings That Don't Matter

Don't add code only to make a finding go away. Before building what a reviewer asks for:

```
IF the finding asks for a "proper" or more complete version:
  grep for real usage
  IF unused: propose removing it instead
  IF used: implement it properly

IF the finding is a style preference with no rule behind it,
   a speculative edge case nothing can reach,
   or hardening for a caller that doesn't exist:
  reject it, with the reason
```

Every added line is maintenance. A finding earns code only when it names a real defect or a real
need.

## Unclear Findings

```
IF any item is unclear:
  STOP: implement nothing yet
  DECIDE each unclear item from the code, log the decision, then implement

WHY: items may be related, and partial understanding produces the wrong change.
```

With findings 1 to 6 where 4 and 5 are unclear, say "I understand 1, 2, 3 and 6, and need
clarification on 4 and 5 before proceeding." Do not fix 1, 2, 3 and 6 first and ask later.

## Implementation Order

1. Clarify anything unclear first.
2. Then implement: blocking issues (breakage, security), then simple fixes, then complex ones.
3. Test each fix on its own.
4. Check for regressions, and apply `verification-before-completion` before reporting the fixes
   done.

## Pushing Back

Push back when a finding:

- breaks existing behaviour
- comes from a reviewer missing context
- asks for something nothing uses
- is technically wrong for this stack
- ignores a legacy or compatibility constraint
- conflicts with a decision Jordan made

Push back with evidence: the file and line, the grep, the test output. Ask specific questions. Bring
Jordan in when the disagreement is architectural.

## Recording the Outcome

List every finding with its disposition:

- **Accepted:** what changed and where.
- **Rejected:** the evidence that the finding is wrong or doesn't matter.
- **Open:** what is needed to settle it, and whose call it is.

When a skill already asks for this list (plan-review's coordinator step, Workshop's review step),
this is the list it means.

## Tone

When a finding is right, state the fix: "Fixed. `parse()` now returns early on empty input
(`src/parse.ts:42`)." Skip the gratitude and the praise ("You're absolutely right!", "Great
catch!"). The change shows you heard it.

When you pushed back and were wrong, say so plainly and move on: "Checked `X`, it does `Y`. You
were right. Fixing." No long apology, and no defence of the earlier pushback.

## Common Mistakes

| Mistake | Fix |
|---------|-----|
| Performative agreement | State the requirement, or just act |
| Applying without verifying | Check the cited code first |
| Batching untested fixes | One at a time, test each |
| Assuming the reviewer is right | Check whether the fix breaks things |
| Avoiding pushback | Correctness over comfort |
| Partial implementation | Clarify every item first |
| Proceeding when you can't verify | State the limit, ask for direction |
| Adding code to silence a finding | Reject it, with the reason |

## GitHub Thread Replies

When replying to inline review comments on a PR, reply in the comment thread
(`gh api repos/{owner}/{repo}/pulls/{pr}/comments/{id}/replies`), not as a top-level PR comment.

---

Adapted from [obra/superpowers](https://github.com/obra/superpowers/blob/main/skills/receiving-code-review/SKILL.md),
MIT License, Copyright (c) 2025 Jesse Vincent.
