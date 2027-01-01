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

1. **Check history first.** Read `~/.claude/retro-history.json` if it exists; its absence is not
   an error, just treat it as no history. If it exists but fails to parse as JSON, treat it as
   corrupt: don't crash the run, note it for the summary line (see step 6), and proceed as if no
   history existed; don't delete or overwrite the file yourself. The log is one file shared across
   every project, so act only on entries that match this session. An entry matches when either
   holds:

   - its `project` field is the reviewed session's project, which is the folder that session started
     in: the `cwd` of the first transcript entry that has one. The current working directory changes
     during a session, so use it only when there is no transcript.
   - its target is shared by every project: anything under `~/.claude` except a
     project's folder in `~/.claude/projects`, the dotclaude repo, the Workshop plugin or the House
     Rules list. Decide by what the target is, not by the signature's
     form or the `home`; a file in any other repo belongs to that repo alone. Where the signature
     names no file or hook (`null`, or a task id), judge from the `proposal` text.

   A relative path inside an entry's signature resolves against that entry's own `project` field,
   never against the current working directory. For every matching entry whose
   status is `pending` or `applied`, `[live:]`-check whether its target now matches what was
   proposed (read the target file or hook registration directly, don't infer from memory). A
   `null`-signature entry has no target to read directly, so its applied-check falls back to
   judging whether current state matches the entry's `proposal` text, the same judgment-call
   approach step 4 uses for decline-matching. Update status to `applied` where confirmed; leave
   `pending` entries as `pending` otherwise. If an entry's target file or path no longer exists at
   all (e.g. the project was deleted), mark that check `[assumed]`-unresolvable and leave the
   entry's status unchanged rather than guessing. This step runs even when no transcript exists
   yet.

2. **Find the session.** If Jordan names one, use it. Otherwise use the current session. Transcripts
   are JSONL files under `~/.claude/projects/<project>/*.jsonl`, where `<project>` is usually the
   folder the session started in, with separators replaced by `-` (e.g.
   `C--Users-jorda-projects-strongbox`). Given a session id, look for its file in every project folder.
   Otherwise the newest file by modification time is usually the current or most recent session.

3. **Read the transcript in parts.** Never read a transcript whole: they run to megabytes. Check
   its size first, then page through it with `Read` using `offset` and `limit`, or grep it for
   signals (`"is_error":true`, `Error`, `retry`, repeated tool names, Jordan's corrections) and
   read around the hits. Note what went wrong and what was slow.

   For every history entry whose status just became (or already was) `applied` in step 1, check
   whether its finding's described problem shows up again in *this session's transcript*, never an
   older transcript: recurrence-checking is scoped to the current session only. A recurrence is
   itself a new, high-severity finding ("previously fixed, recurred") that feeds into the normal
   severity-ranked proposal list in step 6, and it resets that entry's status back to `pending`:
   the original fix is proven insufficient, so the entry re-enters the normal
   propose/approve/decline lifecycle instead of sitting at `applied` forever or being pruned
   silently. An `applied` entry whose recurrence check comes back clean this run is marked ready
   for pruning (removed from the log in step 7). A check is clean only when this session did the kind
   of work the finding is about; otherwise it shows nothing and the entry stays.

4. **Look for candidates in these categories.**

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
     that belong in a check, a skill, the House Rules list or a memory file instead? *Use when* a CLAUDE.md is large.
   - **Tool economy:** did the agent make expensive tool calls that could be streamlined? Is any
     tooling (CLI, MCP server) particularly token-hungry? *Use when* the agent made an expensive
     call.
   - **No-ops:** instructions in steering files that do not change the agent's behaviour. *Use when*
     steering files are large.
   - **Information access:** could the agent get information it lacked? Teeing dev server logs to a
     file, read-only access to a third-party service. *Use when* a crucial piece of information was
     unavailable.

   Tag every candidate `[src:]`, `[live:]`, or `[assumed]` before it's considered for the proposal
   list, using the exact marker definitions in `core/CLAUDE.md`'s "Claims in a plan carry their provenance" section; don't
   redefine them here. First check the candidate against any `declined` entries from step 1's
   history that match this session by step 1's rule. Match by signature
   when the candidate has one, or, when it falls back to the `null`-signature case, by judging
   whether the candidate's proposed text is substantially the same as the declined entry's proposed
   text. A match is dropped, not re-proposed, and that `declined` entry becomes eligible for
   pruning too: it's now been consulted once. For anything that survives the decline check,
   `[live:]`-verify it isn't already true before adding it to the list: read the target file or
   check the hook registration to confirm the fix, rule, or check doesn't already exist. A
   candidate verification rules out is dropped, not listed individually; it only adds to a running
   ruled-out count for the summary line in step 6.

5. **Pick a home for each proposal.** Each one names exactly where the change would go:

   | Home | Use for |
   |------|---------|
   | A check in the repo (linter rule, pre-commit hook, CI job) | Mechanical rules about the code |
   | A Claude Code hook in `settings.json`, set up through the `update-config` skill | Agent behaviour that must happen every time ("before X, run Y", "block Z") |
   | The House Rules list, through `canvas rule propose`, or `canvas rule add` for a rule Jordan stated. On a machine without the list (`~/.claude/rules/house/rules.md`), the machine's own part, `~/.claude/dotclaude-local/CLAUDE.md` | Any rule about what Claude does, asks, stops for or decides, and any preference of Jordan's |
   | `~/.claude/CLAUDE.md` or a repo `CLAUDE.md` | Short, always-relevant facts and navigation pointers. Keep additions sparse: every line loads into every session |
   | A memory file under `~/.claude/projects/<project>/memory/`, indexed in `MEMORY.md` | Facts about a project or a machine that do not fit CLAUDE.md. Never a rule or a preference of Jordan's |
   | A skill in `C:\Users\jorda\projects\dotclaude` (core or profile folder) | A repeatable procedure, or an edit to an existing skill. Develop in a worktree, since the main checkout is live |

6. **Present the proposals in order of severity.** Open with a one-line summary of what the
   verification pass filtered out this run, e.g. "3 candidates ruled out by verification, 2
   resolved items pruned from history" (include a note like "history log unreadable, starting
   fresh this run" when step 1 hit a corrupt file). Then for each proposal: what went wrong (with a
   transcript reference), the proposed change, its home, and whether it is a check or a written
   rule.

7. **Ask through the question tool.** After the written list, put every proposal to Jordan in one
   `AskUserQuestion` call, one question per proposal (batch four at a time if there are more).
   Each question names the proposal and its home, so it stands on its own. The first option is your
   recommendation, its label ending in `(Recommended)`, with a one-line reason in its description.
   Other options cover the real alternatives: a narrower version, a different home, or skipping it.
   Apply only what Jordan picks.

   After Jordan answers each proposal, write or update its entry in `~/.claude/retro-history.json`
   one proposal at a time, as each answer comes back: a newly approved proposal gets a fresh entry
   with status `pending` (approved, not yet verified-applied); a declined one gets status
   `declined`. A fresh entry's `id` is captured at the moment that specific entry is written, not
   once for the whole batch of answers, so two new entries from the same run naturally get
   distinct timestamps. A proposal that originated from a step-3 recurrence updates its existing
   entry in place (same `id`) when Jordan re-approves or re-declines it, rather than minting a new
   entry: it's the same underlying issue resurfacing, not a new one. Every new entry also captures
   a `finding`: a short description of the original problem or evidence from the transcript,
   distinct from the proposal text itself, since that's what a later run's recurrence-check
   (step 3) searches for. Set `last_checked_at` to now on every
   entry touched this run, whether it was checked in step 1, matched in step 3 or 4, newly written,
   or pruned. At the same time, remove every entry marked ready for pruning earlier in this run
   (clean recurrence checks from step 3, consulted `declined` matches from step 4): don't leave
   pruning for a future run. See `reference.md` for the exact entry schema and signature format.

## Implementation and Review

Work goes through two stages. The implementing agent carries the most context pressure: it
explores, writes code and debugs. The reviewing agent receives a diff and needs no exploration. So
standards belong with review, and the implementer's always-loaded context should stay small.

Prose written into CLAUDE.md, memory or skills follows the rules in
`~/.claude/CLAUDE.md` "Prose" and `~/.claude/CLAUDE.md` "Comment and documentation discipline".

---

Adapted from [mattpocock/skills](https://github.com/mattpocock/skills/blob/main/skills/engineering/retro/SKILL.md),
MIT License, Copyright (c) 2026 Matt Pocock.
