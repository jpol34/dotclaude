---
name: dotclaude
description: Use when Jordan wants to sync, check the status of, or first-time set up the dotclaude repo that holds their Claude Code settings (skills, agents, hooks, CLAUDE.md, settings, MCP servers). Invoked as /dotclaude sync, /dotclaude status or /dotclaude first-run.
disable-model-invocation: true
---

# dotclaude

Drives the `dotclaude` repo, which installs Jordan's Claude Code settings into `~/.claude` from a shared core plus one profile (`home`, `work` or `lapis`). Jordan is not a programmer and never types git. Claude runs every command and explains results in plain words.

## Running the CLI

```powershell
pwsh -NoProfile -File <repo>/scripts/dotclaude.ps1 <verb> [flags]
```

`<repo>` is the `repo` value in `~/.claude/dotclaude-local/config.json`. Before first-run that file does not exist, so use `C:\Users\jorda\projects\dotclaude`.

Verbs: `first-run`, `init`, `plan`, `apply`, `status`, `scrub`.
Flags: `-Json`, `-Resolve`, `-Profile`, `-Range`, `-Staged`, `-Message`.

- `-Resolve` takes a JSON object string, for example `'{"claudemd:CLAUDE.md":"repo"}'`. Keys are `<Kind>:<Id>` as shown in `plan -Json`; values are `repo` or `local`.
- `-Profile home|work|lapis` is used by `init`, and by `scrub` when `config.json` does not exist yet.
- `-Range`, or `-Staged` with `-Message`, applies to `scrub`.

Exit codes:

| Code | Meaning | Next step |
|---|---|---|
| 0 | Done | Continue. |
| 1 | Findings or failure | Read the output. For `scrub`, fix each finding (file, line and rule are named, never the matched text) and rerun. For `apply`, report what finished and what failed, then run `plan` again before retrying. |
| 2 | Unresolved conflict | Explain each conflict (see Conflicts), collect Jordan's choice, rerun `apply` with `-Resolve`. |
| 3 | Missing config | Run the first-run procedure. |

## Rules

- Never print a secret value. Secrets live in Strongbox; the repo holds only `{{strongbox:<name>}}` placeholders.
- Never edit files in `~/.claude/dotclaude-local/` except through first-run, or the machine-local `CLAUDE.md` there when sync ports a "this computer only" change on Jordan's OK.
- Keep the repo clone on `main`.
- A skill or tool meant for other people is tested by a fresh agent that plays the end user, not by auditing your own run.
- Describe in plain words what a step will change before it writes (a port into the repo, a commit, a push, `apply`).
- Plain language only: say "your settings", "the shared set", "this computer", not item kinds or action names.

## first-run

1. Run `first-run`. Explain any blocker plainly (missing tool, no Strongbox, managed settings that restrict Claude Code, links that cannot be created).
2. Ask which profile this computer uses: `home` or `work`.
3. On `work`, ask Jordan for the employer names, domains and internal link patterns that must never reach the repo. Write them to `~/.claude/dotclaude-local/scrub.txt`, one per line (`re:<regex>` for a pattern). The list never goes into the repo.
4. Ask what belongs in the machine-local CLAUDE.md part (for example `RAM_GB`). Write it to `~/.claude/dotclaude-local/CLAUDE.md` if there is anything.
5. Run `init -Profile <profile>`, then continue with sync.

## sync

1. Record the current `git rev-parse main`, then `git fetch` in the repo.
2. Run `plan -Json`. For each `local-edit` item, show Jordan the change in plain words and propose where it belongs: the shared core, this profile, or this computer only. On OK, port it into the matching repo file (or the local file for computer-only).
3. Stage the repo changes, including edits made through skill links. Draft a commit message, run `scrub -Staged -Message <draft>`, and fix every finding before committing. Summarise the commit in plain words and commit on OK.
4. Before pulling, run `git merge-base --is-ancestor <main from step 1> origin/main`. If that fails, origin's history was rewritten (rebased or force-pushed) since this clone last synced — stop here, do not pull, and run the `resync-after-rewrite` skill first; a `git pull --no-rebase` against a rewritten history can silently merge the old commits back in, and a later push would put them back on GitHub. Once that skill reports the clone current, resume at this step. Otherwise `git pull --no-rebase`. If a file conflicts, explain both versions plainly (what each one says and what each would change) and let Jordan pick.
5. Run `scrub`, then `git push` (on the work profile, on OK and never with `--force`). The pre-push hook repeats the scrub.
6. Run `plan` and explain it: what will be added, changed or removed, which items wait on a missing secret, and each conflict. On OK, run `apply`, with `-Resolve` for any conflict Jordan decided. Choosing the repo version replaces the file on this computer (a backup is kept); choosing the local version keeps this computer's file and Claude ports it into the repo so the next plan agrees.
7. Report which items now fit this Claude Code version and which no longer fit, with the minimum version each needs. Tell Jordan that settings and MCP changes need a Claude Code restart.

## The Lapis

The `lapis` profile belongs to one device, and `bash <repo>/scripts/lapis.sh` does its first-run and its sync. Run it
in Git Bash on the PC, after the change is on GitHub's `main`: it copies the House Rules to the device without their quotes, pulls the
repo there, runs `apply` and tests the guards. On the device the same command does all but the copy. It takes `-Resolve` as
`apply` does. The device cannot push, so a local edit it reports is ported on the PC.

## Conflicts

A conflict means the repo and this computer both changed an item since the last sync (or an item exists in both with different content). For each, describe the repo version and the local version in a sentence or two, say what picking each means, and wait for Jordan's choice.

## status

Run `status`. Summarise in plain words: pending changes, local edits, conflicts, version fit, missing secrets, and the repo's git state (uncommitted files, ahead and behind counts). Change nothing.
