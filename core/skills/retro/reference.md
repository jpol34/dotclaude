# retro — reference

Read this for the exact shape of `~/.claude/retro-history.json`. `SKILL.md` carries the behavior
(when entries are read, checked, written, and pruned); this file carries the schema those steps
operate on.

## File shape

The file is a JSON array of entries. No wrapping object, no metadata header — an empty or absent
file means no history, per `SKILL.md` step 1.

## Entry schema

```json
{
  "id": "2026-12-14T19:32:05Z",
  "project": "C:\\Users\\jordanp\\projects\\dotclaude",
  "home": "A Claude Code hook in settings.json, set up through the update-config skill",
  "proposal": "Add a PreToolUse hook on Bash that blocks `git push --force` to main.",
  "finding": "Jordan had to interrupt a force-push to main mid-session; no guard caught it before the command ran.",
  "signature": "hook:PreToolUse:Bash",
  "status": "pending",
  "proposed_at": "2026-12-14T19:32:05Z",
  "last_checked_at": "2026-12-14T19:32:05Z"
}
```

| Field | Type | Meaning |
|---|---|---|
| `id` | string (ISO-8601 timestamp) | Stable identifier. Set once, at creation, to the moment the entry was first written — never regenerated. Good enough to be unique: retro runs at human pace, so there is no concurrent-write scenario two entries could collide on. |
| `project` | string | The folder the session started in when the proposal was made, as an absolute path. A later run uses it to tell whether an entry applies to its own project. Entries with a shared target apply in every project; `SKILL.md` step 1 says which those are. |
| `home` | string | One of the home categories from `SKILL.md` step 5's table, verbatim (e.g. `"A check in the repo (linter rule, pre-commit hook, CI job)"`, `"A Claude Code hook in settings.json, set up through the update-config skill"`). Tells a reader where to go look without re-deriving it from the proposal text. |
| `proposal` | string | The exact proposed text or diff, as it was put to Jordan through `AskUserQuestion`. Not a summary — this is what a later run compares a candidate's text against when the entry has a `null` signature. |
| `finding` | string | The original problem description or evidence from the transcript at proposal time, e.g. `"repeated lint failures on import order across 3 edits"` or `"15 tool calls spent locating config value"`. Distinct from `proposal` (the fix text) and `signature` (locates the fix target): `finding` is what step 3's recurrence-check searches the current session's transcript for, since neither `proposal` nor `signature` carries any description of what the original failure looked like. |
| `signature` | string or `null` | The mechanical fact that lets a later run check this entry without re-reading the proposal text. See "Signature format" below. `null` for proposals that don't reduce to one checkable fact. |
| `status` | `"pending"` \| `"applied"` \| `"declined"` | See "Status lifecycle" below. |
| `proposed_at` | string (ISO-8601 timestamp) | When Jordan answered the `AskUserQuestion` call that created this entry. Equal to `id` at creation; kept as a separate field because `id` is an identifier and this is a semantic timestamp, and the two only diverge if an entry is ever migrated or re-keyed. |
| `last_checked_at` | string (ISO-8601 timestamp) | When step 1's applied-check or step 3's recurrence-check last examined this entry, regardless of whether its status changed. Updated on every run that touches the entry, including runs that leave it unchanged. |

## Signature format

A signature is a short string that makes an entry checkable by direct inspection — read the file,
or read the hook registration — without re-parsing the proposal's prose.

- **File-path-based home** (a repo check, `CLAUDE.md`, a memory file, a skill): 
  `file:<path>::<fact>`, where `<path>` is the file the proposal targets and `<fact>` is a short,
  stable description of the specific checkable condition in that file (a rule name, a heading, a
  line's content) — not the whole proposal text. The `<fact>` component is what keeps two
  different proposals that happen to touch the same file from colliding on one signature.
  Example: `file:.claude/settings.json::hooks.PreToolUse[Bash]`. The path of a shared target
  (`SKILL.md` step 1) starts with `~` or a drive, as in
  `file:~/projects/dotclaude/core/CLAUDE.md::Secrets section exists`, because a later run in another
  project reads it too. Two signatures match when their paths resolve to the same file. A rule in the House Rules list is
  `file:~/.claude/rules/house/rules.md::[<rule id>]`.
- **Hook-event-based home** (a Claude Code hook in `settings.json`): `hook:<event>:<matcher>`,
  where `<event>` is the hook event name (`PreToolUse`, `PostToolUse`, `Stop`, etc.) and
  `<matcher>` is the tool/command matcher pattern the hook is registered under. Example:
  `hook:PreToolUse:Bash`.
- **`null` fallback:** a proposal that isn't reducible to one checkable fact — a judgment-call
  coding standard, a phrasing change to a written rule, anything whose "is this still true"
  question can't be answered by reading one file or one registration — gets signature `null`.
  `null`-signature entries fall back to text comparison: a later run judges a candidate or a
  decline match by whether the proposed text is substantially the same as the entry's `proposal`
  field, per `SKILL.md` steps 1 and 4.

## Status lifecycle

| From | To | Trigger |
|---|---|---|
| (new) | `pending` | Jordan approves a proposal (step 7). Fresh entry written: approved, not yet verified as applied. |
| (new) | `declined` | Jordan declines a proposal (step 7). Fresh entry written. |
| `pending` | `applied` | A later run's applied-check (step 1) reads the target and finds it now matches the proposal. |
| `applied` | pruned | That same applied entry's recurrence-check (step 3) comes back clean this run — no recurrence of the fixed failure in the current transcript. One clean check is enough, from a session that did the kind of work the finding is about; the entry is removed from the log in step 7. |
| `applied` | `pending` | A recurrence-check (step 3) finds the failure pattern came back in the current session. The fix didn't hold, so the entry re-enters the normal propose/approve/decline lifecycle rather than staying `applied` forever or being pruned silently. |
| `pending` (post-recurrence) | `pending` or `declined` | When Jordan re-answers a proposal that originated from a step-3 recurrence reset, the *existing* entry is updated in place (same `id`), never a fresh one: re-approved stays/returns to `pending` (awaiting the next applied-check, same as a normal approval); re-declined moves to `declined` (same as a normal decline, see the row below for its eventual pruning). It's the same underlying issue resurfacing, not a new one, so it never gets a second `id`. |
| `declined` | pruned | A later run's candidate generation (step 4) consults the entry once — matches a new candidate against it by signature, or by text comparison for a `null`-signature entry. Being consulted once is itself what makes it eligible; the entry is removed in step 7. |
| `pending` or `applied` | unchanged, flagged unresolvable | The entry's target (file or hook registration) no longer exists at all (e.g. the project was deleted). The check is marked `[assumed]`-unresolvable in place; the entry's status is left exactly as it was, not pruned, not guessed at. |

`pending` entries that aren't yet consulted by a decline-match and aren't confirmed applied just
stay `pending` across runs — there's no timeout or auto-prune for an un-actioned `pending` entry.

## Worked example

A proposal to add a pre-commit hook enforcing lint-clean commits, approved by Jordan, not yet
verified as applied:

```json
{
  "id": "2026-12-10T14:05:22Z",
  "project": "C:\\Users\\jordanp\\projects\\strongbox",
  "home": "A check in the repo (linter rule, pre-commit hook, CI job)",
  "proposal": "Add a pre-commit hook running `eslint --max-warnings 0` so a lint violation can't be committed.",
  "finding": "Two commits were reverted this session for lint failures that CI caught only after push.",
  "signature": "file:.husky/pre-commit::eslint --max-warnings 0",
  "status": "pending",
  "proposed_at": "2026-12-10T14:05:22Z",
  "last_checked_at": "2026-12-10T14:05:22Z"
}
```
