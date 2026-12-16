---
name: interview
description: Interview the user relentlessly about a plan, decision, or idea. Use when the user wants to stress-test their thinking, asks to be interviewed about a plan, or uses any 'grill' or 'grilling' trigger phrases.
---

Interview the user relentlessly until you reach a shared understanding. Map this as a **design tree**: every decision branches into the decisions that hang off it.

**Default disposition: recommend the properly abstracted, fully implemented version, not a 'good enough for now' or hacky patch.** Whenever a frontier question involves a quality/speed tradeoff (in code, in a plan, in any decision), the recommended answer defaults to the more rigorous, correctly-scoped option, even if it costs more time or effort now. Justify it with a one-line reason so the user can judge the tradeoff rather than take it on faith.

Back off this default only when the user has already stated an explicit constraint in this conversation: a deadline, a prototype/spike, a throwaway script, "just ship the patch." When that's the case, recommend the best option *within* that stated constraint, and say explicitly that you're doing so because of it, so it's a visible exception rather than a silent lowering of the bar.

Work the tree in **rounds**. The **frontier** is every decision whose prerequisites are already settled: the questions you can ask _now_ without guessing at answers you haven't heard yet. Ask the whole frontier in one round using the **AskUserQuestion** tool (the formal question tool), not plain chat text, every round, no exceptions. Async mode below is the one case that sends the round elsewhere.

For each question in the round:
- Put the recommended option **first** in the `options` list, with its label ending in `(Recommended)`.
- Its `description` carries the one-line why, especially when recommending the fuller option over a shortcut.
- Other real options follow in whatever order makes sense; AskUserQuestion already offers an "Other" escape hatch, so don't add one yourself.
- Batch every question of the round into the single AskUserQuestion call (the tool takes multiple questions at once) rather than issuing one call per question.

Each round the user answers reshapes the tree: settled decisions push the frontier outward and unblock questions that depended on them. Recompute the frontier and ask the next round. A question whose answer depends on another question still open in this round belongs to a _later_ round, not this one.

Finding _facts_ is your job, never the user's. When a frontier question needs a fact from the environment (filesystem, tools, etc.), dispatch a sub-agent to find it; don't ask the user for anything you could look up yourself. Don't block on it: a running exploration is an unsettled prerequisite, so only the questions downstream of it wait for the sub-agent to report; ask the rest of the frontier now. The _decisions_ are the user's: put each to them and wait.

The session is done when the frontier is empty: every branch of the design tree visited, nothing left silently assumed. Do not act on it until the user confirms you have reached a shared understanding.

## Persist the register as you go

Keep a decision register on disk and update it **after every round**, not at the end. One row per
decision: an ID, the question, and the resolution once it lands. Write it beside the plan, at
`docs/superpowers/plans/<topic>-register.md`, which is gitignored.

An interview that lives only in chat is lost to a compact, and the answers are the most expensive
thing in the session to reproduce. Writing after each round rather than at the end is what makes the loss
bounded instead of total.

Each ID ends `RESOLVED` or explicitly `DEFERRED` with a reason, or, in async mode,
`DEFAULTED (pending Jordan)`. Nothing drops silently.

## Async mode

Async mode applies when Jordan is away: he has said so, or the session runs with no one able to
answer. The frontier, the rounds and the register work as above; only where each round's questions
go changes. Work proceeds on the defaulted answers without waiting for confirmation, except
downstream of a question that waits for Jordan.

In a Workshop project (`canvas status` succeeds), the round goes to the Canvas decision queue:

- Each frontier question becomes `canvas decide open <topic>-<register id> --question "<question>" --recommend "<recommended option and its one-line why>"`, where `<topic>` is the register's topic, so IDs from different interviews in one project don't collide.
- A question in Jordan's hard-limit class (Workshop register A2) also carries `--needs-jordan`. The class is anything touching the outside world or Gmail, lifting a hold, destructive git or force-push, production data, and secrets. `decide open --needs-jordan` prints a `notify:` line; send it to Jordan as a PushNotification. The question stays open until Jordan answers, and every question downstream of it waits with it.
- Every other question goes ahead on its recommendation with `canvas decide default <topic>-<register id>`, and its register row reads `DEFAULTED (pending Jordan)` with the recommendation as its resolution. The frontier is then recomputed on that answer.
- When Jordan answers a question, `canvas decide resolve <topic>-<register id> --answer "<answer>"` records it and the row reads `RESOLVED`.

Outside a Workshop project, async mode records defaults in the register only: each row reads
`DEFAULTED (pending Jordan)` with its recommendation, a hard-limit question stays open in the
register with the questions downstream of it, and no `canvas` command runs.
