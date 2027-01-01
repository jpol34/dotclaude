# dotclaude

Jordan's Claude Code settings: skills, agents, hooks, global CLAUDE.md, settings.json and MCP
server definitions. One shared core plus a `home`, a `work` and a `lapis` profile. Claude runs every sync
through the `/dotclaude` skill.

## Layout

| Path | Contents |
|---|---|
| `core/` | Shared by every machine: `skills/`, `agents/`, `commands/`, `hooks/`, `CLAUDE.md`, `settings.json`, `mcp.json` |
| `profiles/<home\|work\|lapis>/` | Profile additions with the same layout; a profile item wins over a core item of the same name. `profile.json` lists core items to leave out and files to borrow from another profile |
| `requirements.json` | Minimum Claude Code version for frontmatter fields, settings paths and hook events |
| `scripts/` | `dotclaude.ps1` and the PowerShell module it loads; `lapis.sh` installs and updates the Lapis |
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

`bash scripts/lapis.sh`, in Git Bash on the PC, brings the Lapis (Linux, always on) to the state of `main` on GitHub. It
copies the House Rules from the PC without the quotes under them, pulls the clone in `~/projects/dotclaude` there, runs `apply` and checks that
every guard refuses. `pwsh` comes from Nix. The first run also needs
`-Resolve '{"claudemd:CLAUDE.md":"repo"}'`, because the device has a CLAUDE.md of its own.

Left out there: the `ss` and `record` skills and the browser reaper hook (Windows programs only), the `name` and `pi5`
skills (their tools are on the PC), and the MCP servers that need Strongbox, WSL or a browser sign-in. When a guard
cannot start, the `guard-check.sh` hook tells the session. The scrub has no quotes to check there, so it refuses every push from
the device.

## Machine-only files

`~/.claude/dotclaude-local/` holds the profile choice, the manifest of installed items, the
machine-local CLAUDE.md part and, on a work machine, the employer scrub list. None of it is in
this repo. Every push runs a scrub for secrets, for Jordan's quoted words in the House Rules list (the
home and lapis profiles refuse a push without that list), and on the work profile for employer names.

Keep this clone on `main`: skills are linked to it, so its checkout is live. Develop in a worktree.
