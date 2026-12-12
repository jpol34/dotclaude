#!/usr/bin/env node
// UserPromptSubmit hook: surfaces the context percentage the statusline hook
// last recorded, so Claude can proactively /compact instead of relying on
// the built-in auto-compact trigger (unreliable per anthropics/claude-code
// issues #64277, #66144, #38483).
const fs = require('fs');
const path = require('path');
const os = require('os');

// Claude Code's own auto-compact fires around ~83.5% of the window; this hook
// only re-checks once per user turn, so it needs enough margin below that
// hard ceiling to survive one more full turn of tool calls before the next check.
const THRESHOLD_PERCENT = 70;
const STALE_MS = 10 * 60 * 1000; // ignore a stale reading from a different session

const statusFile = path.join(os.homedir(), '.claude', 'context-status.json');

let status = null;
try { status = JSON.parse(fs.readFileSync(statusFile, 'utf8')); } catch { /* no reading yet */ }

if (
  !status ||
  typeof status.usedPercentage !== 'number' ||
  status.usedPercentage < THRESHOLD_PERCENT ||
  Date.now() - status.updatedAt > STALE_MS
) {
  process.exit(0);
}

const pct = Math.round(status.usedPercentage);
process.stdout.write(JSON.stringify({
  hookSpecificOutput: {
    hookEventName: 'UserPromptSubmit',
    additionalContext: `[context monitor] Context window is at ${pct}% used. Built-in auto-compact is unreliable, so proactively run /compact yourself at the next clean stopping point (after finishing the current subtask) instead of waiting for a forced compaction.`,
  },
}));
