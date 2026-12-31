#!/usr/bin/env node
// Hook for the ponder skill. It reminds Claude of the skill when the user types a message, logs what ran, and says
// when the monthly test is due.
// Every failure is silent with exit 0, so it never blocks a message, a tool or the end of a turn.
const fs = require('fs');
const os = require('os');
const path = require('path');
const crypto = require('crypto');

// PONDER_REMIND set to 0 or 1 overrides this.
const REMIND = true;
const REMINDER = 'Open-ended requests in this setup (research, design, planning, a non-trivial build, choosing an approach) go through the `ponder` skill before other work. Replies, answers, status questions and direct instructions are handled directly.';

const NOTICE_STARTS = [
  '<task-notification>',
  '<agent-message from=',
  '[SYSTEM NOTIFICATION',
  '[Subagent hand-back]',
  'Another Claude session sent a message',
  'This session is being continued from a previous conversation',
];
const REPLIES = new Set([
  'yes', 'yep', 'yeah', 'y', 'no', 'nope', 'n', 'ok', 'okay', 'k', 'sure', 'go', 'go ahead', 'continue', 'proceed',
  'do it', 'done', 'correct', 'right', 'thanks', 'thank you', 'great', 'good', 'perfect', 'got it', 'never mind',
  'stop', 'pause', 'halt', 'wait',
]);

const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;
const TEST_EVERY = 30 * DAY;
const CLAIM_LASTS = 6 * HOUR;

const isText = (value) => typeof value === 'string';

function dataDir() {
  return process.env.PONDER_DIR || path.join(os.homedir(), '.claude', 'ponder');
}

function remindersOn(env) {
  if (env.PONDER_REMIND === '0') return false;
  if (env.PONDER_REMIND === '1') return true;
  return REMIND;
}

function skipReason(payload) {
  const text = payload.prompt.trim();
  if (!text) return 'empty';
  if ('/#!'.includes(text[0])) return 'command';
  if (NOTICE_STARTS.some((start) => text.startsWith(start))) return 'notice';
  if (text.split('\n', 1)[0].trimEnd().endsWith('hook feedback:')) return 'notice';
  if (REPLIES.has(text.toLowerCase().replace(/[\p{P}\s]+$/u, ''))) return 'reply';
  return null;
}

// `dir` holds skills/ and hooks/: a profile folder in the repo, or ~/.claude.
function ponderVersion(dir) {
  const hash = crypto.createHash('sha256');
  for (const file of ['skills/ponder/SKILL.md', 'hooks/ponder.cjs']) hash.update(fs.readFileSync(path.join(dir, file)));
  return hash.digest('hex').slice(0, 8);
}

const logFile = () => path.join(dataDir(), 'log.jsonl');

function log(event, session, prompt, fields) {
  try {
    let version = 'unknown';
    try { version = ponderVersion(path.join(__dirname, '..')); } catch { /* the row still counts */ }
    const row = { at: new Date().toISOString(), event, session, prompt, version, ...fields };
    fs.mkdirSync(dataDir(), { recursive: true });
    fs.appendFileSync(logFile(), JSON.stringify(row) + '\n');
  } catch { /* a lost row must not cost the reminder */ }
}

function readLog() {
  return fs.readFileSync(logFile(), 'utf8').split('\n').flatMap((line) => {
    try {
      const row = JSON.parse(line);
      return row ? [row] : [];
    } catch { return []; }
  });
}

function addContext(hookEventName, additionalContext) {
  process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName, additionalContext } }));
}

function onMessage(event, env) {
  const { session_id: session, prompt_id: prompt, prompt: text } = event;
  if (event.agent_id || !isText(session) || !isText(prompt) || !isText(text)) return;
  const skip = skipReason(event);
  const reminded = skip === null && remindersOn(env);
  if (reminded) addContext('UserPromptSubmit', REMINDER);
  log('message', session, prompt, skip === null ? { reminded } : { skip, reminded });
  if (/^\/ponder(?:\s|$)/.test(text.trim())) log('ran', session, prompt, { via: 'typed' });
}

function onSkill(event) {
  const { session_id: session, prompt_id: prompt, tool_input: input } = event;
  if (!input || input.skill !== 'ponder' || !isText(session) || !isText(prompt)) return;
  log('ran', session, prompt, event.agent_id ? { via: 'claude', agent: true } : { via: 'claude' });
}

// A background notice starts a new prompt id, so a stretch belongs to the session's latest run, not to this prompt.
function onStop(event) {
  if (event.agent_id || !isText(event.last_assistant_message)) return;
  const lines = event.last_assistant_message.split('\n').map((line) => line.trimEnd());
  const stretches = new Set(lines.filter((line) => line.startsWith('Stretch:')));
  if (!stretches.size) return;
  const rows = readLog().filter((row) => row.session === event.session_id);
  const at = rows.findLastIndex((row) => row.event === 'ran' && !row.agent);
  if (at < 0 || rows.slice(at).some((row) => row.event === 'message' && !row.skip)) return;
  const run = rows[at].prompt;
  for (const row of rows) if (row.event === 'stretch' && row.prompt === run) stretches.delete(row.text);
  for (const text of stretches) log('stretch', event.session_id, run, { text });
}

function readJson(file) {
  try { return JSON.parse(fs.readFileSync(file, 'utf8')); } catch { return null; }
}

function newestFullResult() {
  const dir = path.join(dataDir(), 'results');
  let newest = null;
  for (const name of fs.readdirSync(dir)) {
    if (!name.endsWith('.json')) continue;
    const result = readJson(path.join(dir, name));
    if (!result || result.kind !== 'trigger' || result.complete !== true || result.scope !== 'full') continue;
    const at = Date.parse(result.at);
    if (!Number.isNaN(at) && (newest === null || at > newest)) newest = at;
  }
  return newest;
}

function dueNotice(lastTest, now, session) {
  const dir = dataDir();
  const claim = path.join(dir, 'due-claimed.json');
  const quiet = { at: new Date(now).toISOString(), session, until: new Date(now + TEST_EVERY).toISOString() };
  return `The monthly ponder test is due. This session has claimed it. Do it alongside the user's work, without asking:
1. Run in the background: node ~/.claude/skills/ponder/scripts/trigger.cjs --arm installed --split all
2. When it completes, report the result to the user in one line, against the result file named in ${path.join(dir, 'baseline.json')}, with the number of rows holding "agent":true in ${path.join(dir, 'log.jsonl')} since the last test (${new Date(lastTest).toISOString()}).
3. If the misses or the false fires are more than 2 cases worse than that baseline, or either crossed its pass mark (15% misses, 10% false fires), also run: node ~/.claude/skills/ponder/scripts/compare.cjs
4. If the trigger test fails, run it once more. A second fail, or a failed comparison, means switching ponder to typed use only, by the steps in ~/.claude/skills/ponder/reference.md, and telling the user.
A test that refuses to start or stays incomplete is not a fail: say why. If it refused because paid credits could be used, write this to ${claim}, which keeps this notice quiet for 30 days: ${JSON.stringify(quiet)}
After any other refusal, leave that file alone, and a later session tries again.`;
}

function onStart(event) {
  if (event.source !== 'startup' || event.agent_id || !isText(event.session_id)) return;
  const now = Date.now();
  const lastTest = newestFullResult();
  if (lastTest === null || now - lastTest <= TEST_EVERY) return;
  const file = path.join(dataDir(), 'due-claimed.json');
  const claim = readJson(file);
  if (claim && (now - Date.parse(claim.at) < CLAIM_LASTS || Date.parse(claim.until) > now)) return;
  fs.writeFileSync(file, JSON.stringify({ at: new Date(now).toISOString(), session: event.session_id }) + '\n');
  addContext('SessionStart', dueNotice(lastTest, now, event.session_id));
}

function handle(event, env) {
  const headless = String(env.CLAUDE_CODE_ENTRYPOINT || '').startsWith('sdk-');
  if (headless && env.PONDER_TEST !== '1') return;
  switch (event.hook_event_name) {
    case 'UserPromptSubmit': onMessage(event, env); break;
    case 'PostToolUse': onSkill(event); break;
    case 'Stop': onStop(event); break;
    case 'SessionStart': if (!headless) onStart(event); break;
  }
}

if (require.main === module) {
  process.on('uncaughtException', () => process.exit(0));
  let raw = '';
  process.stdin.setEncoding('utf8');
  process.stdin.on('data', (chunk) => { raw += chunk; });
  process.stdin.on('end', () => {
    try { handle(JSON.parse(raw), process.env); } catch { /* fail open */ }
  });
}

module.exports = { dataDir, skipReason, ponderVersion, remindersOn };
