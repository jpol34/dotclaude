# research — reference

Read this when you need the reasoning behind a directive in `SKILL.md`, not when running the
skill. `SKILL.md` carries everything required to execute; this file carries why.

## Directive inventory (characterization, Plan A Task 2)

Numbered against `SKILL.md` as it stood after Task 1's corrections, before the split. Every item
here appears in the post-split `SKILL.md`; none were dropped.

1. Never auto-chain into a planning/interview step; end by handing back a report.
2. State the topic and why it matters in 1-2 sentences. Treat scope as confirmed once stated. If
   the product or surface is ambiguous and it changes the research, ask that one question before
   dispatching. If vague in any other way, or in a background run where no one can answer, pick the
   most reasonable scope and state the assumption.
3. Draft an exhaustive, theme-grouped question set. Skip inapplicable themes rather than forcing a
   fixed template.
4. Carry the question list into the final report as its table of contents.
5. Cluster questions into roughly 3-8 research agents, scaled to topic breadth.
6. Launch agents in parallel in a single message, as fresh agents on Sonnet at high; fork only when
   a cluster needs the parent's context.
7. Each agent's prompt must name its specific cluster, use search/fetch tools, prefer primary
   sources, cite what it used, and flag disagreement or low-confidence gaps.
8. Wait for every agent to report before stating any finding.
9. Synthesize by theme, not by agent. Cite sources; flag single-weak-source findings with a
   confidence level.
10. Stop. Hand back the report. A pointer to a follow-up planning step is fine; starting one is not.

## Why these directives exist

- **Why never auto-chain (item 1, 10).** `[doc: research doc, Finding 0]` This skill is explicitly
  the "before" stage of a two-stage process (research, then plan/interview). An agent that treats
  research as a free pass into planning silently skips the checkpoint where a human reads the
  findings and decides what to do with them.
- **Why no mid-dispatch pause (items 2, 4).** `[G17]` A pause that blocks on user input is not
  headless-safe: a background workflow invoking this skill cannot prompt anyone. The question list
  still reaches the user — inside the final report, not as a gate before dispatch.
- **Why parallel agents with named clusters, not one-per-question or one-for-everything (item 5).**
  `[doc: research doc 1A1]` One agent per question is too fine to be worth the dispatch overhead;
  one agent for the whole topic cannot search breadth-first. The 3-8 range is an authoring judgment
  scaled to typical topic breadth, not a measured optimum.
- **Why fresh Sonnet agents at high (item 6).** Only the synthesized findings matter afterward, not
  the raw search/fetch transcript each agent produces. A fork runs on the parent's model, which is
  the costlier tier, and web research does not need the parent's context. The routing table in
  `~/.claude/CLAUDE.md` "Model choice" puts web research on Sonnet at high.
- **Why wait for every agent before stating findings (item 8).** Stating a finding before all
  agents report is a guess dressed as a result — exactly the thing synthesis exists to avoid.
- **Why flag single-weak-source findings instead of presenting them as settled (item 9).** A report
  that reads uniformly confident regardless of source strength hides exactly the information a
  reader needs to decide how much to trust a finding.

## Task 3 additions

- **Non-overlap line (item 7).** `[G11]` Two agents independently researching the same cluster is
  wasted dispatch and produces redundant findings synthesis then has to reconcile. Naming what each
  agent must NOT cover is as load-bearing as naming what it must.
- **Output format in the dispatch prompt (item 7).** `[G11]` Without a stated format, agents return
  prose of inconsistent shape, and synthesis spends effort re-structuring before it can merge.
  Tying the format to evidence class means synthesis receives pre-tagged claims rather than having
  to infer confidence after the fact.
- **Content-farm and hedged-future-tense filters (item 7).** `[doc: research doc 1A4]` Two
  source-quality failure modes recur in practice: SEO-aggregator pages that reword a primary source
  without adding information (citing them adds a citation, not evidence), and hedged future-tense
  phrasing ("could", "may", "is expected to") that reads as a claim but is speculation. Both are
  cheap to miss and cheap to filter once named explicitly.
- **Mandatory re-fetch + verbatim quote before a URL may be cited (item 7).** `[G11]` A URL recalled
  from memory, without confirming the page still says what you remember it saying, is exactly the
  shape of error this skill exists to prevent in everyone else's claims. The rule applies to the
  research skill's own output with the same force.
- **Evidence classes replacing "confidence level" (item 9, Synthesize).** `[G11]` "Confidence
  level" invites a number or a vague high/medium/low that reads as calibrated when it isn't. This
  is **an inference from a calibration failure, not a tested intervention**: nothing in the
  research measured whether primary-quoted / secondary / inferred / not-checked produces
  better-calibrated reports than a confidence scale would. It was chosen because the four classes
  describe *how a claim was obtained*, which a reader can audit, rather than asking the agent to
  self-report a confidence number, which a reader cannot.
- **Stopping criteria without a tool-call ceiling (item 7).** `[G11]` A hard call-count ceiling was
  considered and cut deliberately: this project's own research passes ran anywhere from 15 to 43
  tool calls and produced its best reports in that range, so a fixed ceiling would have cut off
  good research for no measured benefit. "Stop when two consecutive searches return nothing new" is
  a diminishing-returns criterion instead of a budget criterion.
