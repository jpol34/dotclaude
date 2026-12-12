#!/usr/bin/env node
// statusLine command hook: the only Claude Code hook event that receives
// live context_window usage. Persists it so UserPromptSubmit (which does
// not get context_window directly) can read it back.
const fs = require('fs');
const path = require('path');
const os = require('os');

let input = '';
process.stdin.on('data', (d) => { input += d; });
process.stdin.on('end', () => {
  let data;
  try { data = JSON.parse(input); } catch { data = {}; }

  const cw = data.context_window || {};
  const pct = typeof cw.used_percentage === 'number' ? cw.used_percentage : null;
  const statusFile = path.join(os.homedir(), '.claude', 'context-status.json');

  try {
    fs.writeFileSync(statusFile, JSON.stringify({
      usedPercentage: pct,
      remainingPercentage: cw.remaining_percentage ?? null,
      updatedAt: Date.now(),
    }));
  } catch {
    // best-effort; statusline should never crash the UI
  }

  process.stdout.write(pct === null ? 'Context: --' : `Context: ${Math.round(pct)}%`);
});
