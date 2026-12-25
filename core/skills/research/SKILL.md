---
name: research
description: Research a topic exhaustively before planning or building — discuss the goal, draft a comprehensive question set, dispatch parallel research agents against it, and synthesize a findings report. Stops there; does NOT chain into an interview or planning step. Use when the user wants to research, investigate, or survey a topic/technology/approach before deciding what to do about it.
---

PURPOSE
Turn a loose topic into a synthesized, sourced findings report. This is a step that comes BEFORE any planning/interview step you may have (e.g. an "/interview" or plan-mode workflow) — it should never auto-chain into those. It ends by handing back a report, full stop.

See `reference.md` for why each step below is shaped the way it is; read it if a directive seems arbitrary or you need the citation behind it.

PROCESS

1. Discuss
State the topic and why it matters, in a sentence or two — what decision this research should inform. Treat scope as confirmed once the user has stated it. If the request could mean more than one product or surface (Claude chat or Claude Code, web or phone) and the answer changes what to research, ask that one question before dispatching. If it is vague in any other way, or no one can answer (a background run), pick the most reasonable scope and state that assumption plainly in the question set's header, rather than pausing for clarification.

2. Draft the question set
Write an exhaustive set of sub-questions covering the topic, grouped by theme (e.g. prior art/existing solutions, technical tradeoffs, cost/pricing, risks and failure modes, ecosystem/vendor landscape, what would change the answer). Aim for coverage, not padding — skip themes that don't apply rather than forcing a fixed template.

Carry the numbered, grouped question list into the final report as its table of contents, so the caller can see exactly what was asked even though dispatch was not paused for review.

3. Dispatch
Cluster related questions into research agents, aiming for roughly 3-8 clusters scaled to topic breadth — fine enough that each agent has a specific target, coarse enough to parallelize.

Run `canvas status` first. It decides where the clusters live and what caps them, so it comes before any dispatch rather than after the clusters are drawn up.

How many run at once comes from the slots, not from the cluster count:
- In a Workshop project (`canvas status` succeeds), each cluster is a task, added with `canvas add <id> --kind research --title "<cluster>"`. Dispatch the clusters the frontier offers, each with the fields `canvas brief <id> --role research` prints, so the clusters running at once are the free slots and the rest wait in the frontier until a slot frees. When a cluster's report is in, `canvas done <id> --output <report path>` closes its task.
- Outside a Workshop project, the cap is the orchestration policy's light-worker cap in `~/.claude/CLAUDE.md` "Multi-agent orchestration policy" (`floor((RAM_GB - 4) / 2)`), since researchers are read-only. Launch up to the cap at once and start each waiting cluster as a running one reports.

Launch each batch in parallel (a single message with multiple concurrent agent/subagent calls) as fresh agents on Sonnet at high (`model: sonnet`, `effort: high`), since only the synthesized findings are needed afterward, not the raw search/fetch output. A fork runs on the parent's model, so use one only when a cluster needs the parent's context. When a cluster's answer decides an architecture, or its sources conflict on a claim that drives a decision, re-run it on Opus at medium.

Each agent's prompt should:
- Name its specific question cluster, not the whole topic — a reader of just that prompt should know exactly what to go find.
- Name what it must NOT cover — the clusters any sibling agents own — so two agents don't independently research the same ground.
- State the output format: a brief per sub-question, each claim tagged with its evidence class (see Synthesize) and its source.
- Be told to use web search/fetch tools (and any other relevant tools), prefer primary sources over secondhand summaries, and cite what it used (URLs, doc titles). Discount content-farm/SEO-aggregator pages that reword a primary source without adding information, and discount hedged future-tense claims ("could", "may", "is expected to") as speculation, not as fact to report plainly.
- Require a re-fetch and a verbatim supporting quote for every URL before it is cited — a URL recalled from memory without a confirmed quote does not go in the report.
- Say what the fetch tool actually returns: a small model's summary of the page, with quotes capped near 125 characters. A quote it hands back may be a paraphrase, so it is marked "as returned" unless confirmed another way. For real page text, fetch with `curl`; for a PDF, run `pdftotext`. The tool also cannot read a PDF.
- Require the report file to exist early and grow as the agent works: create it with the question list before the first search, and append each finding as it lands. A stopped or stalled agent then leaves its work behind instead of losing it, and its progress is visible in the file. Agent transcripts on disk are empty, so the report file is the only window into a running agent.
- Be told to flag disagreement between sources and areas where it couldn't find a confident answer, rather than smoothing over gaps.
- Stop a cluster when two consecutive searches surface only sources already found, not at a fixed call count.

Wait for every agent to report before stating any finding.

4. Synthesize
Once all agents report, merge their findings into one coherent report organized by the same themes as the question set (not by which agent answered what). For each claim, tag its evidence class instead of a vague confidence level:
- **primary-quoted** — a verbatim quote from a primary source backs this exactly.
- **secondary** — a secondhand summary or aggregator is the best source found.
- **inferred** — no source states this; it follows from combining sources that do.
- **not-checked** — raised but not run down; say what would settle it.

For each theme: the answer(s), the evidence class behind each, and where sources disagree or coverage is thin. Cite actual sources.

5. Stop
End by handing over the findings report. Do not automatically start an interview step, enter planning, or propose next steps as if already decided — the user reads the research and decides what to do next. It's fine to mention that a follow-up interview/planning step exists if they want to sharpen a resulting plan, but that's a pointer, not a continuation.
