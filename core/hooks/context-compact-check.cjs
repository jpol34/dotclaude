#!/usr/bin/env node
// UserPromptSubmit hook: at or above THRESHOLD_PERCENT of the context window, as the statusline hook last recorded
// it, adds a note that states the percentage, that auto-compact runs at the window set in settings
// (autoCompactWindow), and that in a Workshop project the Canvas hooks restore state after it, so decisions and
// standing orders belong in the Canvas. Below the threshold, with no reading, or with a reading older than STALE_MS
// (another session's), it prints nothing.
const fs = require('fs');
const path = require('path');
const os = require('os');

const THRESHOLD_PERCENT = 70;
const STALE_MS = 10 * 60 * 1000;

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
    additionalContext: `[context monitor] The context window is at ${pct}% used. Auto-compact runs at the window set in settings (autoCompactWindow), and compaction needs nothing from Jordan. In a Workshop project the Canvas hooks restore state after it, so decisions and standing orders belong in the Canvas now (canvas order add, canvas decide).`,
  },
}));
