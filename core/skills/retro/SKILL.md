---
name: retro
description: Use when Jordan asks for a retrospective on a coding session, or types /retro. Reads the session transcript and proposes environment changes (checks, hooks, CLAUDE.md, memory, skills) that would make future sessions go better.
disable-model-invocation: true
---

# Retro

Suggest improvements to the agent's **environment** so future sessions go better. The output is a
ranked list of proposals, put to Jordan through the `AskUserQuestion` tool. Make no edits until
Jordan picks which ones to apply.

## Steps

1. **Find the session.** If Jordan names one, use it. Otherwise use the current session. Transcripts
   are JSONL files under `~/.claude/projects/<project>/*.jsonl`, where `<project>` is the working
   directory with separators replaced by `-` (e.g. `C--Users-jorda-projects-strongbox`). The newest
   file by modification time is usually the current or most recent session.

2. **Read the transcript in parts.** Never read a transcript whole: they run to megabytes. Check
   its size first, then page through it with `Read` using `offset` and `limit`, or grep it for
   signals (`"is_error":true`, `Error`, `retry`, repeated tool names, Jordan's corrections) and
   read around the hits. Note what went wrong and what was slow.

3. **Look for candidates in these categories.**

   - **Navigation:** how hard was it to find the right files? Are there hidden dependencies between
     files? Would a navigation pointer help? *Use when* the session spent a long time finding
     something.
   - **Automated checks:** could a check have caught a mistake the agent made? Linting, typing,
     tests, filesystem checks? Read the repo's own check command first (its `package.json` or
     build-tool `lint`/`check` scripts, its CI workflow), because a check that exists but sits
     unwired or silently broken is the finding, and a reinvention is waste. A repo with no
     guardrail (no pre-commit hook and no CI job running its lint, typecheck or test command) is a
     finding in itself. *Use when* the agent made a mistake a check could have caught, or the repo
     has no guardrail at all.
   - **Coding standards:** should a reviewer enforce a new rule, or should a rule be removed or
     clarified? Classify the violation first. A **mechanical** one (a fixed syntactic pattern, a
     banned API, an import shape, a file-location rule) gets a deterministic check: a custom rule in
     the repo's linter, a pre-commit hook, a CI job, or a Claude Code hook in `settings.json`,
     whichever is cheapest given what the repo already has. **Default to building the check over
     writing the rule.** Reserve written rules for genuine judgement calls (cross-file consistency,
     matching the surrounding style), anything no check could ever cover. *Use when* review failed
     to catch a mistake.
   - **Steering file size:** are there instructions in `~/.claude/CLAUDE.md` or a repo `CLAUDE.md`
     that belong in a check, a skill or a memory file instead? *Use when* a CLAUDE.md is large.
   - **Tool economy:** did the agent make expensive tool calls that could be streamlined? Is any
     tooling (CLI, MCP server) particularly token-hungry? *Use when* the agent made an expensive
     call.
   - **No-ops:** instructions in steering files that do not change the agent's behaviour. *Use when*
     steering files are large.
   - **Information access:** could the agent get information it lacked? Teeing dev server logs to a
     file, read-only access to a third-party service. *Use when* a crucial piece of information was
     unavailable.

4. **Pick a home for each proposal.** Each one names exactly where the change would go:

   | Home | Use for |
   |------|---------|
   | A check in the repo (linter rule, pre-commit hook, CI job) | Mechanical rules about the code |
   | A Claude Code hook in `settings.json`, set up through the `update-config` skill | Agent behaviour that must happen every time ("before X, run Y", "block Z") |
   | `~/.claude/CLAUDE.md` or a repo `CLAUDE.md` | Short, always-relevant rules and navigation pointers. Keep additions sparse: every line loads into every session |
   | A memory file under `~/.claude/projects/<project>/memory/`, indexed in `MEMORY.md` | Facts about Jordan, his projects or his preferences that do not fit CLAUDE.md |
   | A skill in `C:\Users\jorda\projects\dotclaude` (core or profile folder) | A repeatable procedure, or an edit to an existing skill. Develop in a worktree, since the main checkout is live |

5. **Present the proposals in order of severity.** For each: what went wrong (with a transcript
   reference), the proposed change, its home, and whether it is a check or a written rule.

6. **Ask through the question tool.** After the written list, put every proposal to Jordan in one
   `AskUserQuestion` call, one question per proposal (batch four at a time if there are more).
   Each question names the proposal and its home, so it stands on its own. The first option is your
   recommendation, its label ending in `(Recommended)`, with a one-line reason in its description.
   Other options cover the real alternatives: a narrower version, a different home, or skipping it.
   Apply only what Jordan picks.

## Implementation and Review

Work goes through two stages. The implementing agent carries the most context pressure: it
explores, writes code and debugs. The reviewing agent receives a diff and needs no exploration. So
standards belong with review, and the implementer's always-loaded context should stay small.

Prose written into CLAUDE.md, memory or skills follows the prose and comment rules in
`~/.claude/CLAUDE.md`.

---

Adapted from [mattpocock/skills](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md),
MIT License, Copyright (c) 2026 Matt Pocock.
