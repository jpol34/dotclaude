---
name: factual-audit-report
description: Use when writing an investigation, audit, or "why did X happen" findings document (artifact, markdown, PR description, incident report) that presents data-driven conclusions and needs to read as neutral evidence rather than a narrated story.
---

# Factual Audit Report

## Overview

Findings documents drift toward narrative: hedge words, causal framing before it's checked, editorializing about what a fact "means." The reader wants the data and the sourced conclusion, not the story of how you got there. This skill is a checklist for stripping that out, both in the writing and in the visual design.

**REQUIRED:** The prose rules in `~/.claude/CLAUDE.md` (see `## Prose`) apply to every draft: no em dashes, no negate-then-escalate, no participial tails, no inflated vocabulary. They are always in context, so there is nothing to run. The rules below are what this skill adds on top of them for evidence-driven reports specifically.

**RELATED:** `artifact-design` for general Artifact fundamentals (theming, fonts, layout). This skill is about *tone and restraint* specifically for evidence-driven reports; apply `artifact-design`'s mechanics on top of it. To publish a report as a document, use `doc`, which fixes the format and structure.

## Writing rules

1. **State the fact, not the narrative arc.** Not "Here's why the data was misleading at first" — just state the mechanism: "Twilio's API returns X, not Y, for blocked sends."
2. **No causal claim without a check.** If you inferred "A caused B" from correlation, timing, or a plausible story, say what you actually verified and what you assumed. When a claim is unverified, write that explicitly: "Whether X was true here was not checked." Do not silently upgrade an assumption to a stated fact — this is the single most common failure mode and the one most damaging to trust once caught.
3. **Every number needs a visible source.** Compliance API field, calculated from dataset X, a specific query. If you can't say where it came from, don't state it as fact.
4. **Cut hedges and framing words**: "worth noting," "here's the pattern," "what this usually points to," "the pattern matters because." Replace with the fact itself.
5. **Re-verify before restating a number.** If a user questions a stat, don't defend the framing — rerun the query. Numbers get corrected mid-report more often than expected (an approximate figure quoted from an early pass, restated later without rechecking against the actual dataset).
6. **When the user corrects your causal model, don't just patch the sentence — re-derive from data.** "The duplicate send isn't the cause, it's the unsolicited request" means recompute which fact is upstream of which, not just swap two words.

## Design rules

Plain, single-palette, high information density. This is a report, not a landing page.

- **One accent color**, used only on numbers/values that need attention. Not one color per category (critical/warning/info creates a legend the reader has to learn).
- **No decorative color-coded tags** ("Primary cause" pills, colored badges). A plain heading and a sentence carry the same information with less visual weight.
- **Evidence boxes (dark, monospace) are for verbatim source material only** — an actual API response, an actual message body, an actual quote. Don't wrap ordinary computed facts in them; that's decoration, not evidence. Default to plain `label: value` lines (a `dl` or simple text) for computed stats.
- **Use the full page width for data** (tables, wide fact grids); constrain prose to ~52–57ch inside that same wide page so paragraphs stay readable without the whole page being a narrow column. (CSS `ch` is the advance of the `0` glyph, which is 1.23–1.41x an average prose character, so `65ch` actually renders 80–92 characters. This applies to HTML artifacts only; a Markdown artifact's measure is fixed by the renderer and is not yours to set.)
- **No narrative title.** "Why X happened" is a story title. Prefer "X: Audit" / "X Findings" / a plain subject + document-type label.

## Quick checklist before publishing

- [ ] Prose rules applied (no em dashes, no negate-then-escalate, no participial tails, no inflated vocabulary)
- [ ] Every causal sentence: is this verified, or should it say "not checked"?
- [ ] Every stat: does it cite where it came from?
- [ ] Any color used for anything other than "this number matters"?
- [ ] Any box styled as evidence that isn't actually a verbatim quote/API response?
- [ ] Title: is it a story, or a subject + label?

## Common mistakes

| Mistake | Fix |
|---|---|
| "Here's why the data was misleading" | State the API/field behavior directly |
| Duplicate/retry framed as "the cause" when it only explains the *log entry*, not the underlying behavior | Ask: what's upstream of what? The retry explains why this shows up as an error; it doesn't explain why the recipient opted out |
| Assumed "unsolicited" / "cold outreach" without checking lead source | State the registered flow as fact; state the recipient's actual history as unchecked |
| Every fact wrapped in a dark evidence box | Reserve evidence boxes for verbatim source text only |
| Three tag colors (critical/warning/info) | One accent, used sparingly |
