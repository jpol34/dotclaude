---
name: land
description: Walk the PR-through-cleanup pipeline — open PR, wait on CI, merge, deploy, verify live, check logs, clean up worktree
---

Run the tail end of the dev pipeline for the current branch/worktree. Do each step for real, don't
assume — and stop to check in with the user before merge and before any destructive cleanup.

1. **Local check** — confirm tests/build are actually passing right now, not from memory. Use the
   `qa-runner` subagent (Sonnet, medium) if verification is likely to produce noisy output.
2. **PR** — `gh pr create` (or check if one already exists) with a real summary of the diff, not a
   restatement of the branch name. Use `/code-review` first if this wasn't already reviewed.
3. **CI** — `gh pr checks --watch` (or equivalent) until it resolves. If it's slow, use
   `ScheduleWakeup`/background polling instead of a blocking sleep loop.
4. **Merge** — confirm with the user, then `gh pr merge`.
5. **Deploy** — trigger/confirm the deploy for the merged commit, through whatever mechanism this
   project actually uses.
6. **Verify live** — if a `deploy-verifier`-style subagent is available for this project/machine,
   hand off to it (Sonnet, medium); otherwise check deploy status, logs, and error rates
   directly, then smoke test the actual feature yourself.
7. **Report** — pass/fail from verification, in a few lines.
8. **Clean up** — only after verification passes: `ExitWorktree`, delete the merged branch
   locally/remotely if appropriate. Confirm before deleting anything if there's any doubt about
   whether work is fully captured upstream.

In a Workshop project (`canvas status` succeeds), `canvas status --json` supplies `mergeAuthority`
and `deploy`, and these steps change:

- **Merge**: with `mergeAuthority` `autonomous` there is no merge confirmation; with `ask`, confirm
  with the user as in step 4. Record each merge with `canvas landed <task> --sha <merge sha>`, then
  check the landed batch with `canvas gate --tasks <ids>`.
- **Deploy**: skipped when `deploy` is `none`, asked of the user when it is `ask`, and run as in
  step 5 when it is `auto`.

Outside Workshop projects the steps above run as written.

If any step fails, stop and surface it — don't proceed to the next step on a red signal.

Use `diagnosing-bugs` to find the cause of a failed check, and `verification-before-completion`
before calling any step passed, the deploy included.
