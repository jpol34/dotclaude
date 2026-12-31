#!/usr/bin/env node
// Hook for the ponder skill. It reminds Claude of the skill when the user types a message, and logs what ran.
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

function handle(event, env) {
  const headless = String(env.CLAUDE_CODE_ENTRYPOINT || '').startsWith('sdk-');
  if (headless && env.PONDER_TEST !== '1') return;
  switch (event.hook_event_name) {
    case 'UserPromptSubmit': onMessage(event, env); break;
    case 'PostToolUse': onSkill(event); break;
    case 'Stop': onStop(event); break;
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
