# dotclaude

Jordan's Claude Code settings: skills, agents, hooks, global CLAUDE.md, settings.json and MCP
server definitions. One shared core plus a `home` and a `work` profile. Claude runs every sync
through the `/dotclaude` skill.

## Layout

| Path | Contents |
|---|---|
| `core/` | Shared by every machine: `skills/`, `agents/`, `commands/`, `hooks/`, `CLAUDE.md`, `settings.json`, `mcp.json` |
| `profiles/<home\|work>/` | Profile additions with the same layout; a profile item wins over a core item of the same name |
| `requirements.json` | Minimum Claude Code version for frontmatter fields, settings paths and hook events |
| `scripts/` | `dotclaude.ps1` and the PowerShell module it loads |
| `tests/` | Pester tests |

## What install does

- Links each skill folder into `~/.claude/skills/` and copies agents, commands and hooks.
- Assembles `~/.claude/CLAUDE.md` from core, the profile, and an optional machine-local part.
- Merges core and profile settings into `~/.claude/settings.json`, changing only the keys it manages.
- Writes MCP servers through `claude mcp add-json`, filling `{{strongbox:<name>}}` placeholders from Strongbox.
- Skips anything the installed Claude Code version is too old for, and removes it if it was installed earlier.

## Verbs

`pwsh scripts/dotclaude.ps1 first-run | init | plan | apply | status | scrub`. `plan` writes
nothing; `apply` refuses while a conflict is unresolved. The `/dotclaude` skill drives them.

## Machine-only files

`~/.claude/dotclaude-local/` holds the profile choice, the manifest of installed items, the
machine-local CLAUDE.md part and, on a work machine, the employer scrub list. None of it is in
this repo. Every push runs a scrub for secrets, for Jordan's quoted words in the House Rules list (the
home profile refuses a push without that list), and on the work profile for employer names.

Keep this clone on `main`: skills are linked to it, so its checkout is live. Develop in a worktree.
