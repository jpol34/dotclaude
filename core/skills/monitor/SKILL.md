---
name: monitor
description: Use when the user wants to watch a running background shell process or subagent for completion or output, rather than polling manually.
---

# Monitor

Set up monitoring on a long-running background shell process or subagent instead of manually polling with sleep loops.

- Use the Monitor tool to stream events from the target process or agent.
- For a background Bash/PowerShell command, monitor its output until it exits or hits a natural checkpoint.
- For a subagent, this is the mechanism to know when it completes rather than guessing at timing.
- Never substitute a sleep-and-poll loop for this.
