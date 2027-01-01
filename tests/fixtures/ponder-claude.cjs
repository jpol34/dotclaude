// Stands in for claude.exe in the ponder tests. It reads the same options, runs the hooks in the settings file, prints
// a stream shaped like Claude Code 2.1.358's and records what it was given in FAKE_DIR.
// FAKE_DIR/plan.json is a list of { kind, match, attempts }: the first rule that fits decides, and its last attempt repeats.
// An attempt: { opening: false, steps, skills, plugins, tools, model, hooks: false, hookEnv, typed: true, log: a row for ponder's log, late: true, event, result, exit, child: true | 'holds' }.
// A step: { call, input, error } | { say } | { sleep } | { raw } | { event } | { swarm: ms }, which starts helpers all that time. `event` replaces fields of the usual
// billing report, null removes one, and false gives no report at all.
const fs = require('fs');
const path = require('path');
const { spawn, spawnSync } = require('child_process');

const dir = process.env.FAKE_DIR;
const args = process.argv.slice(2);
const option = (name) => (args.includes(name) ? args[args.indexOf(name) + 1] : undefined);
const input = fs.readFileSync(0);
const text = input.toString('utf8');
const settings = option('--settings') ? JSON.parse(fs.readFileSync(option('--settings'), 'utf8')) : {};
const userSettingsFile = path.join(process.env.USERPROFILE || process.env.HOME, '.claude', 'settings.json');
const userSettings = option('--setting-sources') === '' || !fs.existsSync(userSettingsFile) ? {} : JSON.parse(fs.readFileSync(userSettingsFile, 'utf8'));

function kindOf() {
  const schema = option('--json-schema');
  if (schema) return JSON.parse(schema).properties.winner ? 'pair' : 'extras';
  if (option('--model') === 'haiku') return 'check';
  if (option('--tools') === undefined) return 'case';
  return text.startsWith('/ponder ') ? 'ponder' : 'plain';
}

function take(prefix) {
  for (let i = 0; ; i++) {
    try { fs.writeFileSync(path.join(dir, `${prefix}-${i}`), '', { flag: 'wx' }); return i; } catch (e) { if (e.code !== 'EEXIST') throw e; }
  }
}

const list = (folder) => (fs.existsSync(folder) ? fs.readdirSync(folder) : []);
const kind = kindOf();
const plan = JSON.parse(fs.readFileSync(path.join(dir, 'plan.json'), 'utf8'));
const at = plan.findIndex((rule) => rule.kind === kind && (!rule.match || text.includes(rule.match)));
if (at < 0 && kind !== 'check') { process.stderr.write(`no rule for ${kind}`); process.exit(9); }
const attempts = at < 0 ? [{}] : plan[at].attempts;
const attempt = attempts[Math.min(take(`rule${at}`), attempts.length - 1)];
const steps = attempt.steps || [{ say: 'OK' }];

const started = Date.now();
const beforeFile = option('--append-system-prompt-file');
const seen = {
  kind, args, settings, cwd: process.cwd(), pid: process.pid, input: input.toString('base64'),
  before: beforeFile ? fs.readFileSync(beforeFile).toString('base64') : null,
  skillCopy: list(path.join(process.cwd(), '.claude', 'skills')),
  files: list(process.cwd()),
  env: Object.fromEntries(Object.entries(process.env).filter(([name]) => /^(PONDER|CLAUDE)/.test(name))),
};
// The runner can end this program at any moment, so the record is replaced whole.
function record() {
  const name = `${process.pid}-${started}.json`;
  fs.writeFileSync(path.join(dir, `part-${name}`), JSON.stringify(seen));
  fs.renameSync(path.join(dir, `part-${name}`), path.join(dir, `seen-${name}`));
}
// On Windows Node ends its own children with it, unless they are detached.
// The lab's folder on its command line is how the tests know a helper again. One that 'holds' keeps the output open.
function helper(stdio) {
  return spawn(process.execPath, ['-e', 'setTimeout(() => {}, 20000)', dir], { stdio, detached: process.platform === 'win32' }).pid;
}
if (attempt.child) seen.child = helper(attempt.child === 'holds' ? ['ignore', 'inherit', 'ignore'] : 'ignore');
record();

const session = `s-${process.pid}`;
const print = (event) => fs.writeSync(1, `${JSON.stringify(event)}\n`);
const wait = (ms) => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const bash = process.platform === 'win32' ? 'C:/Program Files/Git/bin/bash.exe' : 'bash';

function runHooks(event, payload) {
  if (attempt.hooks === false && event !== 'PreToolUse') return true;
  for (const group of [...((userSettings.hooks || {})[event] || []), ...((settings.hooks || {})[event] || [])]) {
    if (group.matcher && group.matcher !== payload.tool_name) continue;
    for (const hook of group.hooks) {
      const done = spawnSync(bash, ['-c', hook.command], {
        input: JSON.stringify({ session_id: session, prompt_id: 'p1', cwd: process.cwd(), hook_event_name: event, ...payload }),
        env: { ...process.env, ...attempt.hookEnv, CLAUDE_CODE_ENTRYPOINT: 'sdk-cli' }, windowsHide: true, encoding: 'utf8',
      });
      if (event === 'PreToolUse' && done.status === 2) return false;
      if (done.status !== 0) { process.stderr.write(done.stderr || String(done.error)); process.exit(8); }
    }
  }
  return true;
}

const enabled = { ...userSettings.enabledPlugins, ...settings.enabledPlugins };
const installed = option('--setting-sources') === '' ? [] : list(path.dirname(userSettingsFile) + '/skills');
const override = settings.skillOverrides || {};
const model = attempt.model || 'claude-test-1';
if (attempt.opening !== false) print({
  type: 'system', subtype: 'init', session_id: session, model, mcp_servers: [],
  tools: attempt.tools || (option('--json-schema') ? ['StructuredOutput'] : option('--tools') === undefined ? ['Bash', 'Read', 'Skill', 'Write'] : option('--tools').split(',').filter(Boolean)),
  skills: attempt.skills || [...new Set([...seen.skillCopy, ...installed, 'example'])].filter((name) => override[name] !== 'off'),
  plugins: attempt.plugins || [...Object.keys(enabled).filter((key) => enabled[key]).map((key) => ({ name: key.split('@')[0] })), { name: 'cc-plugin-verbs' }],
});
runHooks('UserPromptSubmit', { prompt: text });
if (text.startsWith('/ponder ') === false && attempt.typed) runHooks('UserPromptSubmit', { prompt: '/ponder x' });
if (attempt.log) fs.appendFileSync(path.join(process.env.PONDER_DIR, 'log.jsonl'), `${JSON.stringify(attempt.log)}\n`);

let billed = false;
function bill(change = attempt.event) {
  if (change === false) return;
  const info = {
    status: 'allowed', resetsAt: 1798776000, rateLimitType: 'seven_day', overageStatus: 'rejected', overageDisabledReason: 'out_of_credits',
    isUsingOverage: false, ...change,
  };
  for (const name of Object.keys(info)) if (info[name] === null) delete info[name];
  print({ type: 'rate_limit_event', rate_limit_info: info, session_id: session });
  billed = true;
}
const assistant = (content, extra = {}) => print({ type: 'assistant', message: { model, role: 'assistant', content }, parent_tool_use_id: null, session_id: session, ...extra });

const denials = [];
let said = '';
let calls = 0;
for (const step of steps) {
  if (step.sleep) wait(step.sleep);
  else if (step.swarm) for (const until = Date.now() + step.swarm; Date.now() < until; wait(20)) helper('ignore');
  else if (step.raw) fs.writeSync(1, `${step.raw}\n`);
  else if (step.message) print(step.message);
  else if (step.event) bill(step.event);
  else if (step.say !== undefined) {
    said = step.say;
    assistant([{ type: 'text', text: said }]);
    if (!billed) bill();
  } else {
    const id = `toolu_${++calls}`;
    assistant([{ type: 'tool_use', id, name: step.call, input: step.input || {} }]);
    if (!billed && !attempt.late) bill();
    const allowed = step.unguarded || runHooks('PreToolUse', { tool_name: step.call, tool_input: step.input || {} });
    if (!allowed) denials.push({ tool_name: step.call, tool_use_id: id });
    else if (step.call === 'Skill') runHooks('PostToolUse', { tool_name: 'Skill', tool_input: step.input });
    seen.refused = denials.map((denial) => denial.tool_name);
    record();
    print({
      type: 'user', session_id: session, parent_tool_use_id: null,
      message: { role: 'user', content: [{ type: 'tool_result', content: allowed ? 'done' : 'PreToolUse hook error', is_error: !allowed, tool_use_id: id }] },
      ...(!allowed && { tool_result_meta: [{ id, non_execution_kind: 'permission-rule', refused_by: 'hook', permission_decision: { decision: 'reject', source: 'hook' } }] }),
    });
  }
}
if (!billed) bill();

if (attempt.result !== false) {
  const pick = attempt.pick && (text.split('<answer_b>')[0].includes(attempt.pick) ? 'A' : 'B');
  const structured = attempt.pick ? { winner: pick, reason: 'better' } : attempt.reply;
  print({ subtype: 'success', is_error: false, result: said, ...(structured !== undefined && { structured_output: structured }), permission_denials: denials, session_id: session, type: 'result', ...attempt.result });
}
seen.finished = true;
record();
process.exit(attempt.exit || 0);
