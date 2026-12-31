# ponder reference

## Where results are kept

Everything ponder records stays on the machine, in `~/.claude/ponder/`, or in the folder `PONDER_DIR` names. None of it
belongs in the dotclaude repo, which is public.

| Path in that folder | Holds |
|---|---|
| `log.jsonl` | One line per message, ponder run and stretch: time, session, prompt id, version, and the text of a `Stretch:` line. Never the message |
| `cases.json` | The messages the trigger test replays |
| `tasks.json` | The requests the blind comparison uses |
| `results/` | Every past test result. Nothing here is overwritten |
| `baseline.json` | Which trigger result later ones are compared with |
| `due-claimed.json` | Which session has taken on the monthly test |

## The trigger test

`scripts/trigger.cjs` replays every message in `cases.json` in a short headless session and counts how often Claude
starts ponder by itself. It uses plan usage. It starts only when Claude Code reports that paid credits can't be used,
and stops if a later run says otherwise. The sessions can't write files or run commands.

`node ~/.claude/skills/ponder/scripts/trigger.cjs --arm installed`

| Option | Meaning |
|---|---|
| `--arm` | `installed` tests what is live. `reminder` and `skill` test the copy beside the script, with and without the reminder, and only while ponder is not installed |
| `--split` | `tune`, `held` or `all`. `all` if left out |
| `--runs` | Runs per case, 3 if left out and at least 2 |
| `--only` | Case ids, separated by commas |
| `--resume` | A result file from the same version, model, arm and split. Decided cases are kept, and the rest of the split is run. A case with new text needs a new id, or its old result is kept |
| `--parallel` | Sessions at a time, 3 if left out, fewer where memory is short |
| `--timeout` | Seconds one session may take, 300 if left out |

A case in `cases.json` has `id`, `text`, `before` (the assistant message before it, or empty), `expect` (`ponder` or
`direct`), `split` (`tune` or `held`) and `why`.

The test passes with at most 15% misses and 10% false fires. The exit code is 0 for a complete result, passed or not,
1 for an incomplete one and 2 when the test never started. An incomplete result says nothing about ponder: resume it.

## Switching to `/ponder` only

In this state ponder runs when the user types `/ponder` and never by itself. It is the outcome when the tests fail.
The change is made to the released version, in the dotclaude repo (`<repo>` below), and `~/.claude` is never edited by hand.

1. **Worktree.** From the dotclaude clone:
   `git worktree add ../dotclaude-wt/ponder-typed -b ponder-typed main`. Do the next steps there.
2. **Changes.** One commit holds all of these:

   | File | Change |
   |---|---|
   | `profiles/home/skills/ponder/SKILL.md` | Add `disable-model-invocation: true` to the frontmatter. Remove section 5, which points to `reference.md` |
   | `profiles/home/skills/ponder/reference.md` | Delete. It describes only the log, the tests and this switch |
   | `profiles/home/settings.json` | Remove the whole `hooks` key. The core hooks then come from `core/settings.json` again |
   | `profiles/home/hooks/ponder.cjs` | Delete |
   | `profiles/home/skills/ponder/scripts/trigger.cjs` | Delete |
   | `profiles/home/skills/ponder/scripts/compare.cjs` | Delete |
   | `profiles/home/skills/ponder/scripts/session.cjs` | Delete. Only the two scripts above use it |
   | `tests/Ponder.Tests.ps1` | Delete |
   | `tests/PonderSettings.Tests.ps1` | Delete |
   | `tests/PonderTrigger.Tests.ps1` | Delete |
   | `tests/PonderCompare.Tests.ps1` | Delete |
   | `tests/fixtures/PonderRunner.ps1` | Delete |
   | `tests/fixtures/ponder-claude.cjs` | Delete |

   Before removing the `hooks` key, compare it with `core/settings.json`. A hook in it that is neither core's nor
   ponder's stays, along with core's hooks for the same event.
3. **Tests.** In the worktree, run `pwsh -NoProfile -Command "Invoke-Pester tests"`. All of it passes. The skill counts
   in `tests/Integration.Tests.ps1` stay as they are, because the skill itself stays.
4. **Scrub.** Run `pwsh <repo>/scripts/dotclaude.ps1 scrub`. It finds nothing.
5. **Merge.** In the main clone, on `main`: `git merge --ff-only ponder-typed`. If `main` has moved on, merge it into
   the branch and repeat steps 3 and 4 first.
6. **Push.** `git push origin main`.
7. **Apply.** In the main clone, run `pwsh <repo>/scripts/dotclaude.ps1 apply`. It removes the installed hook and its
   settings. The data folder stays.
8. **Check.** `~/.claude/settings.json` names `ponder.cjs` nowhere and still holds every hook command in
   `core/settings.json`. In a new session, typing `/ponder` with a request works, and an open-ended message without it
   doesn't start ponder.
9. **Clean up.** Remove the worktree and the branch, and tell Jordan which test failed and by how much.
