## Telecom provider MCP servers are read-only

The **`telnyx`** MCP server is **read-only — never call a write/mutating endpoint through it**, regardless of what a task seems to need. It reaches production Telnyx, and its `invoke_api_endpoint` tool will happily run anything the API exposes: sending messages, dialing calls, buying numbers, disabling managed accounts. Nothing in the server gates mutations, so the restriction has to hold here.

- Allowed: `list_api_endpoints`, `get_api_endpoint_schema`, and `invoke_api_endpoint` **only** for endpoints whose `operation` is `read`.
- Not allowed: any endpoint with `operation: write`, and anything named `create_*`/`update_*`/`delete_*`/`send_*`/`enable_*`/`disable_*`.
- If a task appears to require a write, stop and ask — do not perform it and report afterward.

The same caution applies to **`bandwidth`** (`createCall`, `createMessage`, `uploadMedia`), **`sinch`** (`send-text-message`, `rent-sinch-virtual-numbers`, `tts-callout`), and **`twilio`** (`TwilioApiV2010--CreateMessage`, `TwilioApiV2010--CreateCall`, `TwilioApiV2010--CreateIncomingPhoneNumber`, `TwilioApiV2010--DeleteIncomingPhoneNumber`): these are production accounts that can spend money or send real traffic. Use them for reads; confirm before any send, purchase, or state change.

The `twilio` server points at a live production account (see Strongbox for the account SID). It is not read-only: every `Create*`/`Update*`/`Delete*` tool it exposes writes to that live account. MCP tool calls do not pass through `PreToolUse` hooks, so this paragraph is advisory on its own, and the four tools named above are additionally listed under `permissions.deny` in `~/.claude/settings.json`, which refuses them mechanically. The write tools not on that list (`UpdateCall`, `UpdateIncomingPhoneNumber`, the SIP and application `Create*` family, and the rest) are governed by this text only: ask first. An authorized write stays possible by removing a deny entry, which is a deliberate and visible act.
