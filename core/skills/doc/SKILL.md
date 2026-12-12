---
name: doc
description: Generates a shareable technical document as a published Markdown artifact. Covers RCAs, research findings, release notes, status reports, audits and design notes. Applies fixed structural rules and publishes to a stable URL that redeploys in place when the document is updated. Use for "/doc", "write this up", "make this a shareable document", "turn this into an artifact I can send the team", or whenever the deliverable is a substantial written document rather than a chat answer. Not for app UI, charts, or interactive pages.
allowed-tools: Artifact, Write, Edit, Read
---

# doc

Publishes a technical document as a Markdown artifact. One look, every time, because the
renderer owns the styling and this skill owns only the structure.

## The format is Markdown. This is not a preference.

**Write Markdown. Never HTML. Write no CSS at all.**

The artifact renderer supplies the palette, the type scale, the light and dark themes
(all four cascade layers, correctly wired), and a print stylesheet. Reproducing any of
that by hand reintroduces the only real failure mode here. A styling surface invites
decoration, decoration accumulates, and every document ends up looking different from the
last. Removing the surface removes the problem permanently rather than by discipline.

If a document genuinely needs interactivity, that is a different job. See **Not for**.

## Raw HTML: exactly three affordances

Raw HTML passes through the renderer unmodified, so restraint here is a rule rather than
a limit. These three earn their place because each fixes a measured gap:

1. **`<h2 id="kebab-slug">`**. Rendered headings carry no `id`, so plain Markdown anchor
   links are dead on arrival. Add explicit ids to every heading a table of contents
   points at.
2. **`<div style="overflow-x:auto">`** wrapping a wide table. `<pre>` scrolls natively,
   tables do not. Without the wrapper a wide table compresses its columns instead.
3. **`<details>` / `<summary>`** for genuinely optional appendices only: raw command
   output, full file lists, verbatim logs. Never for content a reader needs in order to
   decide something.

**Nothing else.** No styled callout divs, no classes, no inline `style` beyond the
overflow wrapper, no fonts, no `<span>`. A blockquote with a bold lead-in carries the same
information as a tinted callout box, and sanctioning `style` once makes it available
everywhere.

## Never use these two constructs

Both render as literal source text rather than as markup:

- **Footnotes** (`[^1]`). Put the aside in parentheses or a following sentence.
- **Definition lists** (`Term` then `: definition`). Use a bold lead-in on a list item.

## Structure: four rules, no template

There is no per-document-type skeleton, because a skeleton produces sections that exist
to be filled rather than because they carry something.

1. **Conclusion first.** State the finding, the decision, or the state of things in the
   opening lines. Not the approach, not the chronology.
2. **Anything requiring action from the reader comes before descriptive detail.** When
   nothing requires action, say so explicitly in one line, then omit the section. Its
   presence then carries information rather than being scaffolding.
3. **Every heading accurately summarises its own section.** A heading is how readers
   navigate a long document, and a vague one destroys that.
4. **Omit a section rather than write "N/A" or "None",** provided rule 2's explicit null
   answer is honoured.

## Publishing

- Write to **`~/.claude/artifacts/<kebab-slug>.md`**, slug derived from the title, one
  file per document.
- **The file path determines the URL.** The same path redeploys in place; a different path
  mints a second artifact. A stable path is what lets a weekly status report keep one link.
- Record the returned URL in an HTML comment at the top of the file after the first
  publish, so a later session can pass it as `url` rather than inferring it.
- `favicon` is required. **Keep it identical across redeploys.** Readers find a tab by its
  icon, and a changed favicon reads as a different document.
- Artifacts are **private until shared** from the page's share menu. Publishing discloses
  nothing.
- **Never unpublish.** It is irreversible, the same artifact cannot be published again,
  and every link anyone saved dies permanently. To retire a document, edit it to say so.

## Before publishing

- [ ] Exactly one `<h1>`, and no heading level skipped downward
- [ ] Every heading targeted by a link has an explicit `id`, and every link resolves
- [ ] Wide tables wrapped in the overflow div
- [ ] No footnotes, no definition lists, no raw HTML beyond the three affordances
- [ ] Action required stated before detail, or explicitly stated as none
- [ ] Every number has a visible source

## Output

```
<artifact URL>
<doc type> · <n> sections · published private
```

Nothing else. Do not restate the document's contents in the chat reply, because the
reader is about to open it.

## Relations

- **`factual-audit-report`** for tone on any evidence-driven document. It owns the writing
  rules for findings and the restraint rules for presentation. This skill does not restate
  them.
- **`artifact-design`** owns artifact mechanics and applies to anything this skill sends
  away.

**Not for:** interactive pages (sortable tables, live charts, inputs a reader
manipulates), application UI, charts and data visualisation, or documents needing sticky
in-page navigation. Those are HTML artifacts; hand them to `artifact-design`. Also not for
chat answers, commit messages, or PR descriptions, which are prose rather than documents.
