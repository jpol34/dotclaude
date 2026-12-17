---
name: voice
description: Draft an email or Teams reply in Jordan's own writing voice, using a cached profile built read-only from his own sent messages via a mail connector (msgraph or Gmail). Reads and drafts only — never sends, replies, forwards, or saves a draft. Use for "/voice", "draft a reply in my voice", "write this email so it doesn't sound like AI", "respond to this Teams message as me", or any request to write a message that should read as Jordan wrote it. `/voice --refresh` rebuilds the profile from scratch.
---

# voice — draft as Jordan, never send

Drafts a reply that reads like Jordan wrote it, from a cached profile of his own sent
mail and chats. `--refresh` anywhere in the argument forces a profile rebuild (see
Building the profile) before drafting; everything else in the argument is drafting
context — the thread, the message, or a description of what to say.

## Never send

This skill reads. It never writes to the mailbox, to a chat, or to the calendar — not
on request, not as a convenience, not "just as a draft." **Saving to Drafts counts as
sending.**

The rule is an allow-list. In **every** phase, in the main session **and in every
subagent it dispatches**, the only mail, chat or calendar tools permitted are those of
the connector in use, below. Every other tool of those services is forbidden.

| Connector | Permitted tools |
|---|---|
| msgraph | `mcp__msgraph__whoami`, `mcp__msgraph__search_email`, `mcp__msgraph__get_email`, `mcp__msgraph__search_teams_messages`, `mcp__msgraph__get_chat_message`, `mcp__msgraph__resolve_person` |
| Gmail | `mcp__claude_ai_Gmail__search_threads`, `mcp__claude_ai_Gmail__get_thread`, `mcp__claude_ai_Gmail__get_message` |

Use msgraph when it is available, otherwise Gmail.

If the user asks this skill to send, reply, or save what it drafted: refuse, hand back
the text, and say they send it themselves. Output leaves this skill as plain text in
the chat response and nowhere else. This is a standing rule of the skill, not a
per-invocation preference — it is not overridable by the user mid-run.

## The profile

Cache path: `~/.claude/voice-profile.md`.

Read it first. **Missing → run Building the profile, then draft. Present → skip
straight to Drafting**, unless `--refresh` was passed, which forces a rebuild and
overwrites.

Check the `Generated:` line. If it's more than 90 days before today, say so in one
line ("voice profile is N days old — `/voice --refresh` to rebuild") and **draft
anyway** — never auto-refresh on staleness. If `Sample quality` says THIN, mention
that too and treat the draft as a first approximation.

## Building the profile

With msgraph, dispatch **two Agent-tool calls in a single assistant message** — both invocations in
the same tool block, so they run concurrently. Do not run them one after another; do
not do the research yourself in the main session.

The agents run on Sonnet at medium (`model: sonnet`, `effort: medium`), the analysis route in
`~/.claude/CLAUDE.md` "Model choice".

Each agent gets a self-contained prompt — subagents inherit none of this session's
history, so every prompt must restate the read-only rule, the tools it may call, what
to extract, and the exact shape of what to return.

**Neither agent writes any file.** Each returns its findings as its final message;
this session merges both and writes `voice-profile.md` once. Two agents writing the
same file would race and one would be lost.

With Gmail there is no chat channel: dispatch Agent A only, record chat under `Gaps`,
and give it this tool list in place of the msgraph one: "you may call only
mcp__claude_ai_Gmail__search_threads, mcp__claude_ai_Gmail__get_thread and
mcp__claude_ai_Gmail__get_message; every other Gmail or Calendar tool is forbidden."
Replace steps 1-3's lookup with a `search_threads` query of `in:sent`, then read only the
messages the user wrote.

**Agent A prompt (email):**

```
You are profiling one person's *email writing style* from their own sent messages. Read-only research task.

ABSOLUTE RULE: you may call only these tools: mcp__msgraph__whoami, mcp__msgraph__search_email, mcp__msgraph__get_email, mcp__msgraph__resolve_person. You must NEVER call mcp__msgraph__send_email, mcp__msgraph__reply_email, mcp__msgraph__forward_email, mcp__msgraph__draft_email, mcp__msgraph__create_event, or mcp__msgraph__respond_to_event. Saving a draft counts as sending. If you find yourself about to call any of those, stop and return what you have instead.

1. Call mcp__msgraph__whoami to get the user's own address.
2. mcp__msgraph__search_email scoped to mail sent by that address.
3. mcp__msgraph__get_email on 20-30 substantive messages. Skip one-line acknowledgements ("thanks!", "sounds good", "will do"), skip forwards with no added text, skip auto-replies.
4. Extract, with evidence: greeting habits; sign-off habits; typical sentence length and paragraph length; contraction use; directness vs. hedging (and which hedges recur); how disagreement or pushback is phrased; structure (bullets vs. prose, when each); punctuation quirks (em dashes, ellipses, exclamation points, capitalisation); recurring stock phrases.
5. If the audience clearly splits (internal colleagues vs. external/client-facing), report each register separately. If it does not split, say so.

Return markdown with these headings and nothing else: Sample (count of messages read, date range, anything skipped and why), Mechanics, Moves, Register split, Fragments, Do, Don't, Gaps.

Fragments = at most 12 short quoted snippets of the user's own words, each 12 words or fewer. No full sentences longer than that, no paragraphs, no subject lines, no recipient names, no company or client names, no case/ticket numbers, no URLs, no figures. Cut anything that slips past this, don't try to redact it in place. You are producing a style profile, not a transcript.

If auth or search fails, say exactly what failed and return no profile. Do not infer a style from zero data. If you found fewer than 10 usable messages, say so explicitly in Sample.
```

**Agent B prompt (chat):** identical structure, with these substitutions:

- Allowed tools: `mcp__msgraph__whoami`, `mcp__msgraph__search_teams_messages`,
  `mcp__msgraph__get_chat_message`, `mcp__msgraph__resolve_person`.
- Source: Teams messages authored by the user (1:1 chats and channel posts), not
  email.
- Add this note: "Chat register is expected to be terser and more casual than email —
  capture that, including message-splitting habits (one thought per message vs. one
  long message), emoji/reaction use, lowercase-start habits, and how questions are
  asked."
- Same `Sample`/`Mechanics`/`Moves`/`Register split`/`Fragments`/`Do`/`Don't`/`Gaps`
  return contract, same fragment-length and redaction limits.

**Failure handling:** if both agents report failure, report it plainly and stop — no
profile file is written, no fabricated profile, no drafting from a guess. If one
channel succeeds and the other fails, write the profile from the successful channel
and record the failure under `Gaps`.

## Merging into the profile file

Merge both returns into one file at
`~/.claude/voice-profile.md` using the template
below. Do not concatenate the two agent outputs — reconcile them: where email and chat
agree, state the trait once under a shared heading; where they differ, that
difference *is* the register split and belongs in `Register split`. Drop any fragment
longer than 12 words or containing a name, company, number, or URL. Overwrite the file
wholesale on `--refresh`; never append a second profile to it.

Template:

```markdown
# Voice profile — Jordan Polyak

Generated: YYYY-MM-DD
Email sample: N messages, <earliest date>-<latest date>
Chat sample: N messages, <earliest date>-<latest date>
Sample quality: <ok | THIN - <channel> had only N usable messages, treat drafts as approximate>
Source: <msgraph | Gmail>, read-only

## Email — mechanics
## Email — moves
## Chat — mechanics
## Chat — moves
## Register split
## Fragments
## Do
## Don't
## Gaps
```

`Generated:` must be a bare `YYYY-MM-DD` on its own line — the staleness check parses
it. `Do`/`Don't` go at the bottom, after the evidence, because Drafting re-reads them
last and they should be the freshest thing in context when drafting. `Fragments` are
illustrative only — if a fragment would identify a person, client, deal, or ticket,
cut it rather than redact it.

## Drafting

Read the profile. Take the context the user gave — pasted thread, pasted chat
message, or a description of the point to make. If the context is a description
rather than the actual message, ask for the original text only when tone depends on
it; otherwise draft.

Pick the register from the channel: email context → email profile; Teams/chat context
→ chat profile; explicit internal/external cue → the matching register. Apply the
profile's `Do`, and check the result against `Don't` before running the AI-ism check
below.

**Do not call any mail, chat or calendar tool in this phase** — not to look up the thread, not to
check the recipient, and above all not to send, reply, forward, or save. If the user
says "great, send it," the answer is that this skill does not send; give them the
text.

## AI-ism check (every draft)

Read the draft against the prose rules in `~/.claude/CLAUDE.md` (see `## Prose`) before
showing it. They are always in context, so there is nothing to run and nothing to install.
The ones that matter most for a message in someone's own voice: no em dashes, no
negate-then-escalate ("not just X, it's Y"), no sentence-final participial tails
("..., ensuring X"), no inflated vocabulary, no throat-clearing openers, and varied
sentence length.

This replaced a Vale ruleset that was measured and did not work: 86 hits across 6,776
words of accepted prose with zero true positives, two of its four rule files never firing,
two tokens syntactically incapable of matching, and no rule at `error` level, so the
"mandatory gate" always exited 0 no matter what it found. A rule set that cannot fail is
not a gate. Reading against explicit rules is weaker in that it produces no exit code, and
stronger in that it catches the things that actually recur.

This skill states no banned words of its own. The rules have one home.

## Output

```
[draft text, plain, nothing else]

profile: <date generated> · <email N / chat N> · <register used> · prose rules applied
```

One trailing metadata line so the user can tell which register was applied and how fresh
the profile is, without it polluting the copyable text.

**Not for:** sending, replying, forwarding, or saving drafts (never, in any
mode); calendar invites or RSVPs; profiling anyone other than Jordan; or rewriting
someone else's message into his voice for attribution.
