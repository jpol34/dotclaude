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
   | `tests/Ponder.Tests.ps1` | Delete |
   | `tests/PonderSettings.Tests.ps1` | Delete |
   | `tests/PonderTrigger.Tests.ps1` | Delete |
   | `tests/PonderCompare.Tests.ps1` | Delete |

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
