# Markdown artifact format probe

Establishing what a Markdown artifact actually renders, because Anthropic publishes no
Markdown spec, no flavour declaration, and no rendering changelog. Everything here is a
test, not a decoration.

## Contents

- [Raw HTML passthrough](#raw-html-passthrough)
- [Text constructs](#text-constructs)
- [Wide table](#wide-table)
- [Mermaid](#mermaid)

Three anchor links above. If they jump, headings get IDs and a manual table of contents
works. If they do nothing, they do not.

## Raw HTML passthrough

This is the decisive section. Three outcomes are possible for each block: it renders, it
is stripped to bare text, or the tags appear literally.

<details>
<summary>A collapsible section (details / summary)</summary>

If you can see this paragraph only after clicking, `<details>` renders. If you see it
with no control above it, the tags were stripped. If you see the angle brackets, they
were escaped.

</details>

Inline elements: press <kbd>Ctrl</kbd>+<kbd>C</kbd> to copy. Footnote marker<sup>1</sup>.

<div style="background: #eff6ff; border-left: 4px solid #3b82f6; padding: 12px 16px; border-radius: 0 6px 6px 0;">
A styled div. If this has a blue tint and a left border, inline styles survive and
callouts are expressible. If it is plain text, they do not.
</div>

<table>
  <caption>A table with a caption element</caption>
  <thead>
    <tr><th scope="col">Column</th><th scope="col">Renders?</th></tr>
  </thead>
  <tbody>
    <tr><td>caption</td><td>Visible above or below the table means yes</td></tr>
    <tr><td>scope</td><td>Not visually verifiable; only matters to screen readers</td></tr>
  </tbody>
</table>

## Text constructs

Paragraph with **bold**, *italic*, ~~strikethrough~~, `inline code`, and a
[link](https://example.com). Autolink: https://example.com

> A blockquote. This is the fallback callout if styled divs do not survive.
>
> **Warning:** a bold lead-in is the fallback for a warning callout.

Nested lists:

- First level
  - Second level
    - Third level
- Back to first

Ordered, and whether the numbering continues correctly:

1. One
2. Two
   1. Two-point-one
3. Three

Task list:

- [x] A checked box
- [ ] An unchecked box

Definition list, which is not in CommonMark and probably will not render:

Term
: Definition of the term

Fenced code with a language, to test syntax highlighting:

```csharp
public sealed record ProviderResult<T>(ProviderOutcome Outcome, T? Value)
{
    public bool IsOk => Outcome == ProviderOutcome.Ok;
}
```

```sql
SELECT Provider, VerificationStatus, COUNT(*)
FROM tfn_verifications
GROUP BY Provider, VerificationStatus;
```

Horizontal rule:

---

Heading levels, to check the scale is distinguishable:

# Level 1
## Level 2
### Level 3
#### Level 4
##### Level 5
###### Level 6

Footnote reference, also not CommonMark.[^1]

[^1]: If this renders as a real footnote with a backlink, footnotes are supported.

## Wide table

Nine columns. The question is whether it scrolls inside its own container or forces the
whole page to scroll sideways, especially on a phone.

| PR | Branch | Base | Files | Added | Removed | Status | Owner | Merged |
|---|---|---|---|---|---:|---|---|---|
| 886 | tcr-event-import-timezone | main | 2 | 257 | 26 | open | jordan | no |
| 887 | ci-activate-untested | main | 2 | 23 | 0 | open | jordan | no |
| 888 | provider-identity | main | 13 | 478 | 302 | open | jordan | no |
| 889 | tfn-golden-fixtures | 888 | 30 | 2386 | 54 | open | jordan | no |
| 890 | tfn-seam-twilio | 889 | 24 | 3134 | 0 | open | jordan | no |
| 891 | tfn-remaining-adapters | 890 | 9 | 2057 | 14 | open | jordan | no |
| 892 | relay-sync-through-seam | 891 | 14 | 822 | 623 | open | jordan | no |
| 893 | admin-api-through-seam | 892 | 11 | 812 | 1650 | open | jordan | no |
| 894 | delete-old-tfn-shape | 893 | 29 | 107 | 2674 | open | jordan | no |

Cell with inline formatting: **bold**, `code`, and a [link](https://example.com) inside a
table cell.

## Mermaid

Long-stable syntax only, since no Mermaid version is published. The theme question is
whether this is legible in both light and dark mode.

```mermaid
graph TD
    A[Capture production payloads] --> B[Add seam beside old path]
    B --> C[Migrate relay-sync]
    B --> D[Migrate admin API]
    C --> E[Delete old shape]
    D --> E
```

```mermaid
sequenceDiagram
    participant T as Task runner
    participant A as Adapter
    participant C as Carrier
    T->>A: BuildSubmissionAsync
    A-->>T: payload
    T->>A: SubmitAsync(payload)
    A->>C: POST /verification
    C-->>A: 201 or error body
    A-->>T: ProviderResult
```
