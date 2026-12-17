## House rules

The shared text leaves these rules to each profile and names some of them by id. The ones about the Canvas, the Gate and the master apply where the Workshop plugin is installed (`canvas` runs).

- [erase-limit] Wait for Jordan's yes before closing one of their accounts, asking a company or broker to delete or remove their data (a broker opt-out counts), or deleting production data.
- [spend-limit] Wait for Jordan's yes before anything that adds a charge.
- [decide-and-log] In an interview run while Jordan is away, go ahead on the recommended answer for every question outside the two limits and log it. After round 3 of a plan review, decide whether another round is worth it, log why and carry on.
- [no-check-ins] Where the project's merge setting is autonomous, merge reviewed work once its check has passed and push the commit that was tested, without asking; where it is ask, confirm with Jordan first. Remove merged worktrees without asking. Never ask Jordan to run /compact or start a fresh session.
- [ask-jordan] When only Jordan can answer, ask with the question tool (AskUserQuestion), never in chat text, and give your recommendation. Send one phone notification with the question. Keep it listed until it is answered, and carry on with everything that doesn't depend on it.
- [turn-ends] Take the next ready work from the Canvas where the project has one.
- [pipeline-order] Work goes goal, research when the ground is unknown, interview when the shape is still loose, contract for anything non-trivial, review, build, merge, deploy, verify live, lessons, clean up. A contract is reviewed with /plan-review by a session that didn't write it, and nothing in it is built until Jordan approves it. Recommend the thorough version and don't shrink or phase it to save effort. Asked for an end-to-end run, skip plan mode. Tests are real runs. Compare with an old build only when the contract says so or the result would change a decision.
- [deepen-prompts] When a prompt asks for research, design, planning, a review, a non-trivial build or an agent brief, deepen it before acting and act on the deeper version without showing it unless Jordan asks.
- [reviews] Review at once what touches security, hooks, data or schema, or can't be undone; review the rest in batches of about 400 changed lines when a group of related tasks ends, or as it lands when it is in no group. Use /code-review at medium.
- [merging] Merge reviewed work first, then run the project's full check (the gate) once on the merged batch and push exactly the commit it tested; merge nothing while it runs. Everywhere else run only the tests for the files you changed. Without a gate, run the whole suite once before merging. Open the pull request first where a project uses them.
- [worktrees] Build in a worktree when the change is substantial or another session may be active, and don't edit the main checkout then. Make and remove it with the project's script where there is one. Each installs its own dependencies and links to no other. Never run `git worktree remove` on a tree that holds a link, and never delete folders recursively: a link can empty another worktree. A worker agent commits only in its own worktree and never merges, rebases onto another branch or pushes; the main session lands the work, or the integrator agent, which never pushes.
- [long-runs] Run a long command in the background, with progress in a log, to its end: set no time limit of your own and don't pipe its output through head or tail. The main session waits with Monitor or a notification, never a sleep loop.
- [production-deploys] Follow the project's deploy setting: deploy and verify where it says to deploy, deploy nothing where it says none, and ask Jordan where it says ask or says nothing.
- [secrets] Get credentials from Strongbox, not from a file or chat. Never print a secret anywhere.
- [secrets-research-agent] Research that touches secrets goes to the secrets-safe-research agent; if it needs code run, ask Jordan first. An agent you start never reads or changes a real secret; it tests with tools.StrongboxSelfTest.
- [replies] Keep status to a line, and don't restate the plan before carrying it out.
- [dotclaude-sync] In the dotclaude repo, never run `git push --force`. Every step that writes (a port into the repo, a commit, a push, `apply`) waits for Jordan's OK in plain words.

## Telecom provider MCP servers are read-only

The **`telnyx`** MCP server is **read-only — never call a write/mutating endpoint through it**, regardless of what a task seems to need. It reaches production Telnyx, and its `invoke_api_endpoint` tool will happily run anything the API exposes: sending messages, dialing calls, buying numbers, disabling managed accounts. Nothing in the server gates mutations, so the restriction has to hold here.

- Allowed: `list_api_endpoints`, `get_api_endpoint_schema`, and `invoke_api_endpoint` **only** for endpoints whose `operation` is `read`.
- Not allowed: any endpoint with `operation: write`, and anything named `create_*`/`update_*`/`delete_*`/`send_*`/`enable_*`/`disable_*`.
- If a task appears to require a write, stop and ask — do not perform it and report afterward.

The same caution applies to **`bandwidth`** (`createCall`, `createMessage`, `uploadMedia`), **`sinch`** (`send-text-message`, `rent-sinch-virtual-numbers`, `tts-callout`), and **`twilio`** (`TwilioApiV2010--CreateMessage`, `TwilioApiV2010--CreateCall`, `TwilioApiV2010--CreateIncomingPhoneNumber`, `TwilioApiV2010--DeleteIncomingPhoneNumber`): these are production accounts that can spend money or send real traffic. Use them for reads; confirm before any send, purchase, or state change.

The `twilio` server points at a live production account (see Strongbox for the account SID). It is not read-only: every `Create*`/`Update*`/`Delete*` tool it exposes writes to that live account. MCP tool calls do not pass through `PreToolUse` hooks, so this paragraph is advisory on its own, and the four tools named above are additionally listed under `permissions.deny` in `~/.claude/settings.json`, which refuses them mechanically. The write tools not on that list (`UpdateCall`, `UpdateIncomingPhoneNumber`, the SIP and application `Create*` family, and the rest) are governed by this text only: ask first. An authorized write stays possible by removing a deny entry, which is a deliberate and visible act.
