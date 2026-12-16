---
name: scope-guard
description: Use when implementation is complete or before creating a PR — reviews the diff against the original task or plan to catch scope creep, unplanned additions, and gold-plating before work lands
---

# Scope Guard

Review what was built against what was asked for. Run before `requesting-code-review` or PR creation.

This checks scope only. Whether the change works is `verification-before-completion`'s job.

## Get the Diff

```powershell
# Resolve the merge base against the tracked remote first
$base = git merge-base origin/main HEAD
git diff $base --stat
git diff $base
```

If `origin/main` isn't the right base (e.g. feature-on-feature branch), resolve manually before diffing.

If a plan file exists, read it. Otherwise use the original task statement.

## What to Flag

**Block the PR:**
- Files changed that weren't in the plan or task
- New dependencies not required by the task
- New abstractions, helpers, or utilities not explicitly needed
- Features added "while I was in there"

**Note but don't block:**
- Test coverage beyond what was required
- Doc changes unrelated to the task
- Refactors outside the task boundary that are low-risk

## Output

**Status:** Clean | Violations Found | Advisory Only

**Violations (if any):**
- `path/to/file` — [what changed] — [why it's out of scope]

**Recommendation:** Trim to scope, or confirm with the user that the additions are intentional before proceeding.
