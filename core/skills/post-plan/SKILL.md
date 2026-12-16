---
name: post-plan
description: Use after finishing an implementation plan — produces a plain-English summary of what was accomplished, what was left undone, and anything worth flagging before moving on. Invoke when the plan is done, the work session is wrapping up, or the user asks for a wrap-up, plan summary, or debrief. Use this even if only part of the plan was completed.
---

# Post-Plan Summary

Produce a plain-English debrief of what the plan did and didn't do. No code. No padding. Stay under 500 words.

## What to cover

### Done
2–5 bullets on what actually changed. Describe outcomes, not task completions — not "added function X" but "the resolver now falls back to Bandwidth when Twilio returns a 404." Include file names or component names where they help orient someone skimming the summary.

### Not done
Anything the plan listed but didn't reach, plus anything discovered mid-plan and explicitly deferred. If everything got done, say so in one line and skip the section.

### Decisions made
Non-obvious choices made during execution — things that aren't obvious from the code and will otherwise vanish. Format: what was chosen, and the one-line reason. Only include if there's something real. Examples: "kept the existing retry loop rather than introducing the new helper — the helper doesn't handle the timeout case yet" or "used a nullable column instead of a default to avoid a table lock on the large table."

### Watch out for
Only include this section if there's something real:
- An irreversible step that ran (migration executed, table renamed, external record created)
- An assumption that was made but not verified (e.g., "assumes cache is warm on first deploy")
- A temporary workaround now living in the codebase
- A fragile dependency or timing sensitivity introduced

Omit the section entirely if there's nothing genuinely worth flagging. Don't invent items to fill it.

## Tone and length
- Plain English. Short sentences. Lead with the most important thing in each section.
- Technical detail is welcome where it helps (file paths, function names, error codes) — not to fill space.
- The whole output must stay under 500 words.
- Don't open with "Here's your post-plan summary." Just start with the content.
- Avoid section headers that are too formal — "Done", "Not done", "Watch out for" as simple bold labels is fine.

## After the summary
If the session was long or hit repeated friction (wrong turns, slow searches, mistakes a check could have caught), end with one line suggesting Jordan run `/retro`.
