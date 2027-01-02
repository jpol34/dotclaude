# dotclaude

Jordan's Claude Code settings: skills, agents, hooks, global CLAUDE.md, settings.json and MCP
server definitions. One shared core plus a `home`, a `work` and a `lapis` profile. Claude runs every sync
through the `/dotclaude` skill.

## Layout

| Path | Contents |
|---|---|
| `core/` | Shared by every machine: `skills/`, `agents/`, `commands/`, `hooks/`, `CLAUDE.md`, `settings.json`, `mcp.json` |
| `profiles/<home\|work\|lapis>/` | Profile additions with the same layout; a profile item wins over a core item of the same name. `profile.json` lists core items to leave out, and the skills and files to borrow from another profile |
| `requirements.json` | Minimum Claude Code version for frontmatter fields, settings paths and hook events |
| `scripts/` | `dotclaude.ps1` and the PowerShell module it loads; `lapis.sh` installs and updates the Lapis, and `lapis-task.ps1` runs it each day |
| `tests/` | Pester tests; `scripts/test.ps1 -All` runs them all |

## What install does

- Links each skill folder into `~/.claude/skills/` and copies agents, commands and hooks.
- Assembles `~/.claude/CLAUDE.md` from core, the profile, and an optional machine-local part.
- Merges core and profile settings into `~/.claude/settings.json`, changing only the keys it manages.
- Writes MCP servers through `claude mcp add-json`, filling `{{strongbox:<name>}}` placeholders from Strongbox.
- Skips anything the installed Claude Code version is too old for, and removes it if it was installed earlier.

## Verbs

`pwsh scripts/dotclaude.ps1 first-run | init | plan | apply | status | scrub`. `plan` writes
nothing; `apply` refuses while a conflict is unresolved. The `/dotclaude` skill drives them.

## The Lapis

The Lapis is a Linux device that is always on, and Claude Code there has what the PC has. What differs, each with its
reason, is in `profiles/lapis/differences.json`; `tests/LapisParity.Tests.ps1` fails on a difference that the list does not
explain and on an entry that no longer differs.

`bash scripts/lapis.sh`, in Git Bash on the PC, brings it up to date:

- From the PC it sends the House Rules without the quotes under them, Workshop's `live` branch, and the keys that the
  servers of the `lapis` profile name. A key goes through one pipe from the PC's Strongbox vault to the vault there.
- On the device it pulls `main` from GitHub into `~/projects/dotclaude`, installs the programs that Nix does not have, runs
  `apply` and checks every guard, key and server. A part that fails does not stop the others.
- It ends with 0 when all is well, with 1 when something has to be repaired, and with 75 when trying again later is enough:
  the Lapis is away, or another run is going there. A run started by hand on the device has no time limit and blocks
  the others while it lasts.
- `~/.local/state/dotclaude-setup.json` on the device holds the time of the last good run and the last error. jordanbot's
  healer reads it and reports 7 days without a good run.

`scripts/lapis-task.ps1` installs a Windows task that runs it at sign-in and once a day, hidden, and each hour again while
the Lapis is away; `-Remove` takes the task away. Its log is `%LOCALAPPDATA%\dotclaude\lapis.log`.

Servers with a browser sign-in need Jordan once. The run names each of them with the command for the PC:
`ssh -t lapis "bash -lc 'claude mcp login <name> --no-browser'"`.

On a device with a CLAUDE.md of its own the first run also needs `-Resolve '{"claudemd:CLAUDE.md":"repo"}'`. When a guard cannot
start, the `guard-check.sh` hook tells the session. The scrub has no quotes to check there, so it refuses every push from
the device.

## Machine-only files

`~/.claude/dotclaude-local/` holds the profile choice, the manifest of installed items, the
machine-local CLAUDE.md part and, on a work machine, the employer scrub list. None of it is in
this repo. Every push runs a scrub for secrets, for Jordan's quoted words in the House Rules list (the
home and lapis profiles refuse a push without that list), and on the work profile for employer names.

Keep this clone on `main`: skills are linked to it, so its checkout is live. Develop in a worktree.
