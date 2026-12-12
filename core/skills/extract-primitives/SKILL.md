---
name: extract-primitives
description: Use when the user wants their Claude/Cursor settings and project conventions scanned to find what's reusable across machines or repos.
---

# Extract Primitives

Scan the user's Claude/Cursor configuration (global settings, CLAUDE.md/AGENTS.md files, skills, hooks, MCP config) and the current project's conventions, then identify what's generic enough to reuse elsewhere versus what's tied to this machine or repo.

- Read: `~/.claude/CLAUDE.md`, `~/.claude/settings.json`, `~/.claude/skills/`, project-level `CLAUDE.md` / `.cursor/rules/`.
- Classify each finding as **portable** (general workflow preference, naming convention, tool-usage pattern) or **local** (hardcoded paths, repo-specific commands, machine-specific env).
- Present portable items grouped by type (skill, hook, settings snippet, convention) with a suggested destination (global vs. project-level).
- Don't move or copy anything automatically — this is a discovery pass; let the user decide what to adopt.
