// What the two ponder tests share: starting a session that touches nothing real, reading its stream, checking that no
// run can be charged for, and writing results. Run directly, this file is the hook that refuses tools in those sessions:
//   node session.cjs guard <trigger|compare> <session folder>
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawn } = require('child_process');
const { parseArgs } = require('util');

const WINDOWS = process.platform === 'win32';
const CONFIG = process.env.CLAUDE_CONFIG_DIR || path.join(os.homedir(), '.claude');
const OWN_TREE = path.resolve(__dirname, '..', '..', '..');

// Thrown before any test session has run: the test did not start.
class Refusal extends Error {}

const slashes = (file) => file.replace(/\\/g, '/');
const readJson = (file) => JSON.parse(fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, ''));

// --- the hook that refuses tools ---

const ALLOWED = {
  trigger: ['Skill', 'ToolSearch', 'Read', 'Grep', 'Glob'],
  compare: ['Skill', 'WebSearch', 'WebFetch'],
};

function realPath(file) {
  try { return fs.realpathSync.native(file); } catch {
    const parent = path.dirname(file);
    return parent === file ? file : path.join(realPath(parent), path.basename(file));
  }
}

function isInside(folder, target) {
  let file = target.trim();
  if (file.startsWith('~') || file.includes('\0')) return false;
  if (WINDOWS) file = file.replace(/^\/([a-z])(?=\/|$)/i, '$1:/');
  const rel = path.relative(realPath(folder), realPath(path.resolve(folder, file)));
  return rel !== '..' && !rel.startsWith(`..${path.sep}`) && !path.isAbsolute(rel);
}

function mayUse(policy, folder, { tool_name: tool, tool_input: input }) {
  if (!ALLOWED[policy].includes(tool)) return false;
  if (tool === 'Read') return isInside(folder, input.file_path);
  if (tool !== 'Grep' && tool !== 'Glob') return true;
  // A Glob pattern can hold a path of its own.
  if (tool === 'Glob' && /\.\.|:|(?:^\s*|[{,])[\\/~]/.test(input.pattern)) return false;
  return input.path === undefined || isInside(folder, input.path);
}

function guard(policy, folder) {
  const refuse = () => {
    process.stderr.write('This tool is off in this session.');
    process.exit(2);
  };
  process.on('uncaughtException', refuse);
  if (!mayUse(policy, folder, JSON.parse(fs.readFileSync(0, 'utf8')))) refuse();
  // Nobody can answer a permission question in the comparison, and its tools only read the web.
  if (policy === 'compare') process.stdout.write(JSON.stringify({ hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'allow' } }));
}

// --- finding things ---

function loadPonder(installed) {
  const own = fs.existsSync(path.join(OWN_TREE, 'hooks', 'ponder.cjs'));
  const tree = own && !installed ? OWN_TREE : CONFIG;
  return { tree, ...require(path.join(tree, 'hooks', 'ponder.cjs')) };
}

const installedParts = () => ['skills/ponder/SKILL.md', 'hooks/ponder.cjs'].filter((file) => fs.existsSync(path.join(CONFIG, file)));

function findClaude() {
  const fake = process.env.PONDER_CLAUDE;
  if (fake) {
    if (!process.env.PONDER_DIR) throw new Refusal('PONDER_CLAUDE is set without PONDER_DIR, so a stand-in would write among the real results.');
    return [process.execPath, fake];
  }
  const own = process.env.CLAUDE_CODE_EXECPATH;
  if (own && fs.existsSync(own) && (!WINDOWS || /\.exe$/i.test(own))) return [own];
  for (const dir of (process.env.PATH || '').split(path.delimiter).filter(Boolean)) {
    const places = WINDOWS
      ? [path.join(dir, 'claude.exe'), ...(fs.existsSync(path.join(dir, 'claude.cmd')) ? [path.join(dir, 'node_modules', '@anthropic-ai', 'claude-code', 'bin', 'claude.exe')] : [])]
      : [path.join(dir, 'claude')];
    const found = places.find((file) => fs.existsSync(file));
    if (found) return [found];
  }
  throw new Refusal('Claude Code was not found.');
}

// --- billing ---

const BILLING_ROUTE = /^(?:ANTHROPIC_(?:API_KEY|AUTH_TOKEN|BASE_URL)|CLAUDE_CODE_USE_(?:BEDROCK|VERTEX|FOUNDRY|MANTLE|GATEWAY|GATEWAY_AUTH|ANTHROPIC_AWS|ANTHROPIC_GOOGLE_CLOUD))$/i;

function settingsFiles() {
  const managed = WINDOWS ? path.join(process.env.ProgramFiles || 'C:/Program Files', 'ClaudeCode')
    : process.platform === 'darwin' ? '/Library/Application Support/ClaudeCode' : '/etc/claude-code';
  const extra = path.join(managed, 'managed-settings.d');
  return [
    path.join(CONFIG, 'settings.json'),
    path.join(CONFIG, 'remote-settings.json'),
    path.join(managed, 'managed-settings.json'),
    ...(fs.existsSync(extra) ? fs.readdirSync(extra).filter((name) => name.endsWith('.json')).map((name) => path.join(extra, name)) : []),
  ].filter((file) => fs.existsSync(file));
}

function refuseOtherBilling() {
  const routes = (env) => Object.keys(env || {}).filter((name) => BILLING_ROUTE.test(name) && env[name] !== '');
  const inEnv = routes(process.env);
  if (inEnv.length) throw new Refusal(`another billing route is set in the environment: ${inEnv.join(', ')}.`);
  for (const file of settingsFiles()) {
    let settings;
    try { settings = readJson(file); } catch { throw new Refusal(`${file} can't be read, so other billing routes can't be ruled out.`); }
    const found = routes(settings.env);
    if (settings.apiKeyHelper) found.push('apiKeyHelper');
    if (found.length) throw new Refusal(`another billing route is set in ${file}: ${found.join(', ')}.`);
  }
}

function billingProblem(event) {
  const info = event.rate_limit_info || {};
  const code = info.errorCode || event.errorCode;
  if (code) return `Claude Code reported the usage error ${code}.`;
  if (info.overageStatus !== 'rejected') return `paid credits could be used: overageStatus is ${info.overageStatus ?? 'missing'}, not rejected.`;
  if (info.isUsingOverage !== false) return `paid credits could be in use: isUsingOverage is ${info.isUsingOverage ?? 'missing'}, not false.`;
  if (info.status === 'rejected') return 'the plan has no usage left for now.';
  return null;
}

const ACCOUNT_ERRORS = ['authentication_failed', 'oauth_org_not_allowed', 'billing_error'];
const SIGN_IN_TEXT = /\/login|not logged in|sign-in was not accepted|failed to authenticate|oauth token (?:has )?(?:expired|been revoked)/i;

// --- one session ---

function openFolder() {
  const root = fs.mkdtempSync(path.join(realPath(os.tmpdir()), 'session-'));
  const folder = { root, work: path.join(root, 'work'), data: path.join(root, 'data') };
  fs.mkdirSync(folder.work);
  fs.mkdirSync(folder.data);
  return folder;
}

const closed = new Set();

function closeFolder(folder) {
  closed.add(folder);
  try { fs.rmSync(folder.root, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch (error) {
    process.stderr.write(`Could not remove ${folder.root}: ${error.code}\n`);
  }
}

const OFF_PLUGINS = ['agents-observe', 'workshop'];
const pluginName = (key) => key.split('@')[0];

function userPlugins() {
  const file = path.join(CONFIG, 'settings.json');
  return fs.existsSync(file) ? Object.keys(readJson(file).enabledPlugins || {}) : [];
}

const quote = (text) => `'${text.replace(/'/g, `'\\''`)}'`;
const nodeHook = (matcher, ...args) => ({
  ...(matcher && { matcher }),
  hooks: [{ type: 'command', command: [process.execPath, ...args].map((arg) => quote(slashes(arg))).join(' '), shell: 'bash' }],
});

// `hookTree` is the tree whose ponder.cjs is registered, or null when one is already live.
function writeSettings(folder, { policy, hookTree, extra = {} }) {
  const hooks = { PreToolUse: [nodeHook(null, __filename, 'guard', policy, folder.work)] };
  if (hookTree) {
    const file = path.join(hookTree, 'hooks', 'ponder.cjs');
    Object.assign(hooks, { UserPromptSubmit: [nodeHook(null, file)], PostToolUse: [nodeHook('Skill', file)], Stop: [nodeHook(null, file)] });
  }
  const off = userPlugins().filter((key) => OFF_PLUGINS.includes(pluginName(key)));
  const file = path.join(folder.root, 'settings.json');
  fs.writeFileSync(file, JSON.stringify({ enabledPlugins: Object.fromEntries(off.map((key) => [key, false])), hooks, ...extra }));
  return file;
}

function copySkill(tree, folder) {
  fs.cpSync(path.join(tree, 'skills', 'ponder'), path.join(folder.work, '.claude', 'skills', 'ponder'), { recursive: true, dereference: true });
}

const BASE_ARGS = ['-p', '--output-format', 'stream-json', '--verbose', '--strict-mcp-config', '--no-session-persistence', '--disallowedTools', 'mcp__*'];

// These tie a child to the session that started the test.
const SESSION_ENV = ['CLAUDECODE', 'CLAUDE_PID', 'CLAUDE_CODE_SESSION_ID', 'CLAUDE_CODE_CHILD_SESSION', 'CLAUDE_CODE_CHILD_NOTES_DIR',
  'CLAUDE_CODE_BRIDGE_SESSION_ID', 'CLAUDE_CODE_MESSAGING_SOCKET', 'CLAUDE_CODE_MESSAGING_TOKEN', 'CLAUDE_CODE_ENTRYPOINT'];

function sessionEnv(folder, remind) {
  const env = { ...process.env, PONDER_TEST: '1', PONDER_DIR: folder.data };
  for (const name of [...SESSION_ENV, 'PONDER_REMIND']) delete env[name];
  if (remind !== undefined) env.PONDER_REMIND = remind;
  return env;
}

// Ends a session and all it started, and looks again until nothing is left: a program can start one more helper while its
// tree is being read, and Windows then keeps that helper, sometimes frozen for good. An id alone names no process, because
// Windows gives it out again, so each is known by its id and start time. It reads one session a line, and answers each.
const END_TREE = String.raw`
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [void](Get-CimInstance Win32_Process -Property ProcessId) } catch { }
while ($line = [Console]::In.ReadLine()) {
  $number, $id, $start = $line -split ' '
  try {
    $root = [uint32]$id
    $since = [DateTimeOffset]::FromUnixTimeMilliseconds([long]$start).LocalDateTime
    $tree = New-Object Collections.ArrayList
    $known = @{}
    $stuck = @{}
    do {
      $all = @(Get-CimInstance Win32_Process -Property ProcessId, ParentProcessId, CreationDate | Where-Object { $_.CreationDate })
      $holder = @{}
      foreach ($p in $all) { $holder[$p.ProcessId] = $p }
      if (-not $tree.Count) {
        $first = $holder[$root]
        $born = if ($first -and $first.CreationDate -le $since) { $first.CreationDate } else { $since }
        [void]$tree.Add(@{ Id = $root; Born = $born })
      }
      for ($i = 0; $i -lt $tree.Count; $i++) {
        $parent = $tree[$i]
        $now = $holder[$parent.Id]
        foreach ($p in $all) {
          if ($p.ParentProcessId -ne $parent.Id -or $p.CreationDate -lt $parent.Born) { continue }
          if ($now -and $now.CreationDate -gt $parent.Born -and $p.CreationDate -ge $now.CreationDate) { continue }
          $key = '{0} {1}' -f $p.ProcessId, $p.CreationDate.Ticks
          if ($known[$key]) { continue }
          $known[$key] = $true
          [void]$tree.Add(@{ Id = $p.ProcessId; Born = $p.CreationDate })
        }
      }
      $live = @($tree | Where-Object { $holder[$_.Id] -and $holder[$_.Id].CreationDate -eq $_.Born -and -not $stuck[$_.Id] })
      foreach ($one in $live) {
        try { $process = [Diagnostics.Process]::GetProcessById($one.Id) } catch { continue }
        try {
          # An open handle keeps the id from being given out again.
          [void]$process.Handle
          if ([Math]::Abs(($process.StartTime - $one.Born).TotalMilliseconds) -ge 1) { continue }
          $process.Kill()
          if (-not $process.WaitForExit(5000)) { throw 'it did not end' }
        } catch {
          if ($process.HasExited) { continue }
          $stuck[$one.Id] = $true
          [Console]::Error.WriteLine('Could not end process {0}: {1}' -f $one.Id, $_.Exception.Message)
        }
      }
    } while ($live.Count)
  } catch {
    [Console]::Error.WriteLine('Could not end all of a session: ' + $_.Exception.Message)
  }
  [Console]::Out.WriteLine($number)
}
`;

// The program that runs END_TREE. It stays ready, because a session goes on using the plan while one starts.
let ender = null;

function openEnder() {
  if (!WINDOWS || ender) return;
  const powershell = path.join(process.env.SystemRoot || 'C:/Windows', 'System32/WindowsPowerShell/v1.0/powershell.exe');
  const env = { ...process.env };
  // PowerShell 7 puts its own modules on this path, and Windows PowerShell can't load them.
  for (const name of Object.keys(env)) if (/^PSModulePath$/i.test(name)) delete env[name];
  // It would otherwise write a module cache, into the current folder where the home folder is unusual.
  env.PSModuleAnalysisCachePath = 'nul';
  const child = spawn(powershell, ['-NoProfile', '-NonInteractive', '-OutputFormat', 'Text', '-EncodedCommand', Buffer.from(END_TREE, 'utf16le').toString('base64')],
    { env, stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true });
  const own = ender = { child, waiting: new Map(), count: 0 };
  const gone = () => {
    if (ender === own) ender = null;
    if (own.waiting.size) process.stderr.write('The program that ends sessions stopped, so a helper may be left.\n');
    for (const done of own.waiting.values()) done();
  };
  child.on('error', gone);
  child.on('exit', gone);
  child.stdin.on('error', () => { /* its exit tells */ });
  let rest = '';
  child.stdout.setEncoding('utf8');
  child.stdout.on('data', (chunk) => {
    const lines = (rest + chunk).split('\n');
    rest = lines.pop();
    for (const line of lines) own.waiting.get(Number(line))?.();
  });
}

function closeEnder() {
  ender?.child.stdin.end();
  ender = null;
}

// Settles once the session's processes are gone. `since` is a time at which the session had started.
function endTree(child, since) {
  if (!WINDOWS) {
    try { process.kill(-child.pid, 'SIGKILL'); } catch { /* already gone */ }
    return Promise.resolve();
  }
  openEnder();
  const { waiting, child: program } = ender;
  const number = ++ender.count;
  return new Promise((resolve) => {
    waiting.set(number, () => {
      waiting.delete(number);
      child.kill();
      resolve();
    });
    program.stdin.write(`${number} ${child.pid} ${since}\n`);
  });
}

class Runner {
  constructor(timeoutSeconds) {
    this.claude = findClaude();
    this.timeout = timeoutSeconds * 1000;
    this.stopped = null;
    this.model = null;
    this.live = new Set();
    openEnder();
    for (const signal of ['SIGINT', 'SIGTERM', 'SIGHUP']) process.on(signal, () => this.stop('the test was interrupted.'));
  }

  stop(reason) {
    if (this.stopped !== null) return;
    this.stopped = reason;
    for (const end of this.live) end();
  }

  // One request that can't use tools or Jordan's setup. Nothing else runs until it shows that credits can't be used.
  async checkBilling() {
    refuseOtherBilling();
    const folder = openFolder();
    let stream;
    try {
      stream = await this.run(folder, ['--model', 'haiku', '--tools', '', '--setting-sources', ''], 'Reply OK.');
    } finally { closeFolder(folder); }
    if (this.stopped !== null) throw new Refusal(this.stopped);
    if (!this.billingSeen) throw new Refusal(`the check run gave no billing report${stream.problem ? ` (${stream.problem})` : ''}.`);
  }

  // `settled(stream)` may end the run early, once its billing report is in. `policy` names the tools it may use.
  run(folder, args, input, { policy, remind, settled = () => false } = {}) {
    const stream = { policy, init: null, calls: [], answered: new Set(), refused: new Set(), billed: false, asked: false, result: null, problem: null };
    return new Promise((resolve) => {
      if (this.stopped !== null) return resolve(stream);
      const [program, ...first] = this.claude;
      const child = spawn(program, [...first, ...BASE_ARGS, ...args], {
        cwd: folder.work, env: sessionEnv(folder, remind), windowsHide: true, detached: !WINDOWS, stdio: ['pipe', 'pipe', 'pipe'],
      });
      const since = Date.now();
      let ending = false;
      let finished = false;
      let ended = Promise.resolve();
      const end = () => {
        if (ending) return;
        ending = true;
        folder.cut = true;
        ended = endTree(child, since);
      };
      const timer = setTimeout(() => {
        if (ending) return;
        stream.problem = 'it passed the time limit';
        end();
      }, this.timeout);
      const finish = (code) => {
        if (finished) return;
        finished = true;
        clearTimeout(timer);
        this.live.delete(end);
        child.stdout.destroy();
        child.stderr.destroy();
        if (!ending && code !== 0) stream.problem ??= `it ended with exit code ${code}`;
        if (stream.asked && !stream.billed) this.stop('a run gave no billing report, so credits can\'t be ruled out.');
        ended.then(() => resolve(stream));
      };
      this.live.add(end);

      let rest = '';
      const take = (line) => {
        if (ending || !line.trim()) return;
        try {
          this.read(stream, line);
          // With every call answered no hook is running. On Windows a hook's shell can outlive its session.
          if (stream.billed && stream.calls.every((call) => stream.answered.has(call.id)) && settled(stream)) end();
        } catch (error) { stream.problem = `its output could not be read (${error.message})`; }
      };
      child.stdout.setEncoding('utf8');
      child.stdout.on('data', (chunk) => {
        const lines = (rest + chunk).split('\n');
        rest = lines.pop();
        lines.forEach(take);
      });
      child.stdout.on('end', () => take(rest));
      child.stderr.resume();
      child.stdin.on('error', () => { /* the exit code tells */ });
      child.on('error', (error) => {
        stream.problem = `it could not start (${error.code})`;
        finish(null);
      });
      child.on('close', finish);
      // A process left behind can hold the pipes open after the session itself is gone.
      child.on('exit', (code) => setTimeout(() => {
        if (finished) return;
        if (!ending) ended = endTree(child, since);
        ended.then(() => finish(code));
      }, 5000).unref());
      child.stdin.end(input);
    });
  }

  read(stream, line) {
    let event;
    try { event = JSON.parse(line); } catch {
      if (line.trimStart().startsWith('{')) stream.problem = 'its output had a broken line';
      return;
    }
    const content = Array.isArray(event.message?.content) ? event.message.content : [];
    if (event.type === 'system' && event.subtype === 'init') {
      stream.init ??= event;
    } else if (event.type === 'rate_limit_event') {
      const problem = billingProblem(event);
      if (problem) return this.stop(problem);
      stream.billed = this.billingSeen = true;
    } else if (event.type === 'assistant') {
      if (ACCOUNT_ERRORS.includes(event.error)) return this.stop(`Claude Code could not use the account (${event.error}).`);
      if (event.message?.model !== '<synthetic>') stream.asked = true;
      if (event.parent_tool_use_id) return;
      for (const block of content) {
        if (block.type === 'tool_use' && !stream.calls.some((call) => call.id === block.id)) stream.calls.push(block);
      }
    } else if (event.type === 'user') {
      for (const meta of event.tool_result_meta || []) {
        if (meta.refused_by || meta.permission_decision?.decision === 'reject') stream.refused.add(meta.id);
      }
      for (const block of content) {
        if (block.type !== 'tool_result') continue;
        stream.answered.add(block.tool_use_id);
        const call = stream.calls.find(({ id }) => id === block.tool_use_id);
        if (call && stream.policy && !block.is_error && !ALLOWED[stream.policy].includes(call.name)) {
          return this.stop(`the tool ${call.name} ran, though this test turns it off.`);
        }
      }
    } else if (event.type === 'result') {
      stream.result = event;
      for (const denial of event.permission_denials || []) stream.refused.add(denial.tool_use_id);
      if (event.is_error && SIGN_IN_TEXT.test(event.result || '')) this.stop('the sign-in has expired.');
    }
  }

  // Results from two models can't be added up.
  sameModel(model) {
    this.model ??= model;
    if (model !== this.model) this.stop(`the model changed from ${this.model} to ${model}.`);
    return model === this.model;
  }
}

// --- judging one session ---

function logRows(folder) {
  const file = path.join(folder.data, 'log.jsonl');
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8').split('\n').filter(Boolean).map((line) => JSON.parse(line)) : [];
}

const listsPonder = (stream) => Array.isArray(stream.init?.skills) && stream.init.skills.includes('ponder');

// Why the opening message doesn't show the setup a test session needs, or null.
function setupProblem(stream) {
  if (!stream.init) return 'it gave no opening message';
  if (!Array.isArray(stream.init.skills) || !Array.isArray(stream.init.plugins)) return 'its opening message lists no skills or plugins';
  const on = stream.init.plugins.map((plugin) => plugin.name).filter((name) => OFF_PLUGINS.includes(name));
  return on.length ? `a plugin that must be off was on: ${on.join(', ')}` : null;
}

function answerOf(stream) {
  const { result } = stream;
  if (!result || result.is_error || result.subtype !== 'success' || typeof result.result !== 'string') return null;
  return result.result.trim() ? result.result : null;
}

// Runs `attempt` and once more if it throws. Returns { value } or { error }.
async function withRetry(runner, label, attempt) {
  let error;
  for (let i = 0; i < 2 && runner.stopped === null; i++) {
    try {
      const value = await attempt();
      if (runner.stopped === null) return { value };
    } catch (e) {
      error = e.message;
      if (runner.stopped === null) process.stderr.write(`${label}: ${error}.${i ? '' : ' Trying once more.'}\n`);
    }
  }
  return { error: error ?? 'the test stopped' };
}

async function pool(runner, items, size, work) {
  const queue = [...items];
  await Promise.all(Array.from({ length: size }, async () => {
    while (queue.length && runner.stopped === null) {
      try { await work(queue.shift()); } catch (error) { runner.stop(`the test itself failed (${error.message}).`); }
    }
  }));
}

// --- options, test sets and results ---

function readOptions(names) {
  try {
    const { values } = parseArgs({ options: Object.fromEntries(names.map((name) => [name, { type: 'string' }])) });
    return values;
  } catch (error) { throw new Refusal(error.message); }
}

function wholeNumber(values, name, fallback, least = 1) {
  if (values[name] === undefined) return fallback;
  const number = Number(values[name]);
  if (!Number.isInteger(number) || number < least) throw new Refusal(`--${name} must be a whole number of at least ${least}.`);
  return number;
}

// CLAUDE.md "Multi-agent orchestration policy" sizes heavy workers this way, and RAM_GB there is the machine's memory.
function parallelRuns(values) {
  let ram = Math.round(os.totalmem() / 2 ** 30);
  try { ram = Number(/\bRAM_GB: (\d+)/.exec(fs.readFileSync(path.join(CONFIG, 'dotclaude-local/CLAUDE.md'), 'utf8'))[1]); } catch { /* not set here */ }
  const most = Math.max(1, Math.floor((ram - 4) / 4));
  const asked = wholeNumber(values, 'parallel', 3);
  if (asked > most) process.stderr.write(`Running ${most} at a time: this machine's memory allows no more.\n`);
  return Math.min(asked, most);
}

// Loads cases.json or tasks.json. `check` returns what is wrong with an entry, or null.
function loadSet(dir, name, check) {
  const file = path.join(dir, name);
  let entries;
  try { entries = readJson(file); } catch (error) { throw new Refusal(`${file} can't be read (${error.code || 'bad JSON'}).`); }
  if (!Array.isArray(entries) || !entries.length) throw new Refusal(`${file} holds no entries.`);
  const ids = new Set();
  entries.forEach((entry, i) => {
    const wrong = !entry?.id || typeof entry.id !== 'string' ? 'has no id'
      : ids.has(entry.id) ? 'repeats an id'
      : typeof entry.text !== 'string' || !entry.text.trim() ? 'has no text' : check(entry);
    if (wrong) throw new Refusal(`entry ${i + 1} of ${file} ${wrong}.`);
    ids.add(entry.id);
  });
  return entries;
}

function pickIds(entries, only) {
  if (only === undefined) return entries;
  const ids = only.split(',').map((id) => id.trim()).filter(Boolean);
  const unknown = ids.filter((id) => !entries.some((entry) => entry.id === id));
  if (!ids.length || unknown.length) throw new Refusal(`--only names no entry${unknown.length ? `: ${unknown.join(', ')}` : ''}.`);
  return entries.filter((entry) => ids.includes(entry.id));
}

// Keeps one new file up to date, so a killed test can be resumed.
class ResultFile {
  constructor(dir, suffix) {
    this.dir = path.join(dir, 'results');
    this.suffix = suffix;
    this.at = new Date();
  }

  save(result) {
    if (!this.file) this.claim();
    const text = `${JSON.stringify({ at: this.at.toISOString(), ...result }, null, 2)}\n`;
    fs.writeFileSync(`${this.file}.part`, text);
    fs.renameSync(`${this.file}.part`, this.file);
  }

  claim() {
    fs.mkdirSync(this.dir, { recursive: true });
    for (;; this.at = new Date(this.at.getTime() + 1000)) {
      const [date, time] = this.at.toISOString().split('T');
      const file = path.join(this.dir, `${date}T${time.slice(0, 8).replace(/:/g, '')}-${this.suffix}.json`);
      try {
        fs.writeFileSync(file, '', { flag: 'wx' });
        this.file = file;
        return;
      } catch (error) { if (error.code !== 'EEXIST') throw error; }
    }
  }
}

// Exit code 0: complete. 1: incomplete or broken. 2: never started.
async function start(main) {
  try { process.exitCode = await main(); } catch (error) {
    process.exitCode = error instanceof Refusal ? 2 : 1;
    process.stderr.write(error instanceof Refusal ? `Not started: ${error.message}\n` : `${error.stack}\n`);
  }
  closeEnder();
  if (![...closed].some((folder) => folder.cut)) return;
  // A hook of a session that was cut off can still write its log row, which brings the folder back.
  await new Promise((resolve) => setTimeout(resolve, 1000));
  for (const folder of closed) closeFolder(folder);
}

module.exports = {
  CONFIG, Refusal, ResultFile, Runner, answerOf, closeFolder, copySkill, installedParts, listsPonder, loadPonder, loadSet, logRows,
  openFolder, parallelRuns, pickIds, pluginName, pool, readJson, readOptions, setupProblem, start, userPlugins, wholeNumber, withRetry, writeSettings,
};

if (require.main === module && process.argv[2] === 'guard') guard(process.argv[3], process.argv[4]);
