---
name: handoff
description: Use when ending a work session or switching context — captures branch state, exact next step, decisions made, and anything deferred so the next session picks up without reading docs
---

# Handoff

Capture session state before stepping away. Produces a compact pickup note.

## Run First

```powershell
git branch --show-current
git log --oneline -5
git status --short
```

## State to Capture

- **Branch / PR:** branch name + PR number/URL if open
- **Last completed:** specific — cluster, tool, file, commit
- **Exact next step:** specific enough that no docs need reading (e.g. "start `twilio_get_campaign_status` seed: run integration test against live API first, check bench baseline after")
- **Decisions made this session:** non-obvious choices and the one-line reason (these vanish otherwise)
- **Set aside:** anything explicitly deferred and why — include the word "set aside" so future sessions can grep
- **Open questions:** unresolved items the next session should know about

## Output

Write to wherever the project already keeps handoffs, matching the existing filenames rather than inventing a scheme. In `relay` that is `docs/dev-setup/handoff-<topic>-YYYY-MM-DD.md`. Elsewhere, look for a sibling of the project's other working docs before falling back to the repo root. Update the relevant project memory entry if state has meaningfully changed.

Paste a condensed version as a final message so Jordan can confirm accuracy before closing.
