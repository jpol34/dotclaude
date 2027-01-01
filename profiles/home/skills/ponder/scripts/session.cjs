// What the two ponder tests share: starting a session that touches nothing real, reading its stream, checking that no
// run can be charged for, and writing results. Run directly, this file has two uses:
//   node session.cjs guard <trigger|compare> <session folder>   the hook that refuses tools in those sessions
//   node session.cjs gate <program> <arguments>                 starts a session's program once it is in its job (Windows)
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

// On Windows each session runs in a job object. Windows puts every program that a session starts into the job, and ending the
// job ends exactly those. Node can't make a job, so one PowerShell program holds them all, and its own end ends them too.
// It reads one request a line and answers each with 'ok' or 'no <reason>':
//   hold <number> <process id>   keeps the process open, so that Windows can't give its id to another program
//   join <number>                puts it in a new job
//   end <number>                 ends the job, and answers once no program is left in it
const HOLD_JOBS = String.raw`
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;

public sealed class Session {
  const int ProcessList = 3, ExtendedLimits = 9;
  const uint KillOnJobClose = 0x2000, WaitAndQuery = 0x101000;
  const int MoreData = 234;

  [StructLayout(LayoutKind.Sequential)] struct Limits {
    public long ProcessTime, JobTime;
    public uint Flags;
    public UIntPtr LeastMemory, MostMemory;
    public uint Processes;
    public UIntPtr Affinity;
    public uint Priority, Scheduling;
    public ulong Reads, Writes, Others, ReadBytes, WriteBytes, OtherBytes;
    public UIntPtr ProcessMemory, JobMemory, PeakProcessMemory, PeakJobMemory;
  }

  [DllImport("kernel32", SetLastError = true)] static extern IntPtr CreateJobObject(IntPtr security, IntPtr name);
  [DllImport("kernel32", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int kind, ref Limits limits, int size);
  [DllImport("kernel32", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int kind, IntPtr list, int size, IntPtr written);
  [DllImport("kernel32", SetLastError = true)] static extern bool AssignProcessToJobObject(IntPtr job, IntPtr process);
  [DllImport("kernel32", SetLastError = true)] static extern bool TerminateJobObject(IntPtr job, uint exitCode);
  [DllImport("kernel32")] static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool inside);
  [DllImport("kernel32")] static extern IntPtr OpenProcess(uint access, bool inherit, int id);
  [DllImport("kernel32")] static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
  [DllImport("kernel32")] static extern bool CloseHandle(IntPtr handle);

  readonly Process process;
  IntPtr job;

  public Session(int id) {
    process = Process.GetProcessById(id);
    IntPtr opened = process.Handle;
  }

  static void Check(bool done) { if (!done) throw new Win32Exception(); }

  public void Join() {
    job = CreateJobObject(IntPtr.Zero, IntPtr.Zero);
    Check(job != IntPtr.Zero);
    Limits limits = new Limits { Flags = KillOnJobClose };
    Check(SetInformationJobObject(job, ExtendedLimits, ref limits, Marshal.SizeOf(typeof(Limits))));
    Check(AssignProcessToJobObject(job, process.Handle));
  }

  int[] Members() {
    for (int room = 256; ; room *= 2) {
      int size = 8 + room * IntPtr.Size;
      IntPtr list = Marshal.AllocHGlobal(size);
      try {
        if (QueryInformationJobObject(job, ProcessList, list, size, IntPtr.Zero)) {
          int[] ids = new int[Marshal.ReadInt32(list, 4)];
          for (int i = 0; i < ids.Length; i++) ids[i] = (int)(long)Marshal.ReadIntPtr(list, 8 + i * IntPtr.Size);
          return ids;
        }
        if (Marshal.GetLastWin32Error() != MoreData) throw new Win32Exception();
      } finally { Marshal.FreeHGlobal(list); }
    }
  }

  public void End() {
    List<IntPtr> opened = new List<IntPtr>();
    try {
      if (job == IntPtr.Zero) return;
      Stopwatch time = Stopwatch.StartNew();
      // A program that was being started while the job was ended can still turn up in it.
      for (int[] ids = Members(); ids.Length > 0; ids = Members()) {
        if (time.ElapsedMilliseconds > 5000) throw new TimeoutException(ids.Length + " of its programs did not end");
        int first = opened.Count;
        foreach (int id in ids) {
          IntPtr member = OpenProcess(WaitAndQuery, false, id);
          if (member != IntPtr.Zero) opened.Add(member);
        }
        Check(TerminateJobObject(job, 1));
        // A program leaves the job a little before it lets go of its files and folder.
        for (int i = first; i < opened.Count; i++) {
          bool inside;
          if (IsProcessInJob(opened[i], job, out inside) && inside) WaitForSingleObject(opened[i], (uint)Math.Max(0, 5000 - time.ElapsedMilliseconds));
        }
        Thread.Sleep(1);
      }
    } finally {
      foreach (IntPtr member in opened) CloseHandle(member);
      if (job != IntPtr.Zero) CloseHandle(job);
      process.Dispose();
    }
  }
}
'@
$sessions = @{}
while ($line = [Console]::In.ReadLine()) {
  $request, $number, $id = $line -split ' '
  $answer = 'ok'
  try {
    if ($request -eq 'hold') { $sessions[$number] = New-Object Session ([int]$id) }
    elseif ($request -eq 'join') { $sessions[$number].Join() }
    elseif ($sessions[$number]) {
      $session = $sessions[$number]
      $sessions.Remove($number)
      $session.End()
    }
  } catch { $answer = 'no ' + ($_.Exception.GetBaseException().Message -replace '\s+', ' ') }
  [Console]::Out.WriteLine($answer)
}
`;

// It stays ready, because compiling takes longer than a session takes to start.
let holder = null;
// Longer than compiling takes, or ending several sessions at 5 seconds each.
const HOLDER_WAIT = 30000;

function openHolder() {
  if (holder) return holder;
  const powershell = path.join(process.env.SystemRoot || 'C:/Windows', 'System32/WindowsPowerShell/v1.0/powershell.exe');
  const env = { ...process.env };
  // PowerShell 7 puts its own modules on this path, and Windows PowerShell can't load them.
  for (const name of Object.keys(env)) if (/^PSModulePath$/i.test(name)) delete env[name];
  // It would otherwise write a module cache, into the current folder where the home folder is unusual.
  env.PSModuleAnalysisCachePath = 'nul';
  const program = spawn(powershell, ['-NoProfile', '-NonInteractive', '-OutputFormat', 'Text', '-EncodedCommand', Buffer.from(HOLD_JOBS, 'utf16le').toString('base64')],
    { env, stdio: ['pipe', 'pipe', 'inherit'], windowsHide: true });
  const waiting = [];
  let gone = false;
  // A holder that hangs is killed, which ends every job it holds.
  const limit = () => setTimeout(() => program.kill(), HOLDER_WAIT).unref();
  const own = holder = {
    count: 0,
    close: () => {
      program.stdin.end();
      limit();
    },
    // Settles with the answer, or with null when the program has stopped.
    ask: (request) => new Promise((resolve) => {
      if (gone) return resolve(null);
      const timer = limit();
      waiting.push((answer) => {
        clearTimeout(timer);
        resolve(answer);
      });
      program.stdin.write(`${request}\n`);
    }),
  };
  const stopped = () => {
    gone = true;
    if (holder === own) holder = null;
    for (const resolve of waiting.splice(0)) resolve(null);
  };
  program.on('error', stopped);
  program.on('exit', stopped);
  program.stdin.on('error', () => { /* its exit tells */ });
  let rest = '';
  program.stdout.setEncoding('utf8');
  program.stdout.on('data', (chunk) => {
    const lines = (rest + chunk).split(/\r?\n/);
    rest = lines.pop();
    for (const line of lines) waiting.shift()?.(line);
  });
  return own;
}

function closeHolder() {
  holder?.close();
  holder = null;
}

const PIPES = ['pipe', 'pipe', 'pipe'];
const NO_HOLDER = 'the program that holds its job stopped';

// A session's program, and everything it starts. `opened` settles once the program may start, with what went wrong or null.
class SessionProgram {
  constructor(program, args, options) {
    if (!WINDOWS) {
      this.child = spawn(program, args, { ...options, detached: true, stdio: PIPES });
      this.opened = Promise.resolve(null);
      return;
    }
    // The program must not start anything before it is in its job, so a gate takes its place in the job first.
    this.child = spawn(process.execPath, [__filename, 'gate', program, ...args], { ...options, windowsHide: true, stdio: [...PIPES, 'pipe'] });
    this.holder = openHolder();
    this.number = ++this.holder.count;
    this.child.stdio[3].on('error', () => { /* the exit code tells */ });
    this.opened = this.open();
  }

  async open() {
    const { child } = this;
    const failed = (answer) => `it could not be put in a job (${answer?.replace(/^no /, '') ?? NO_HOLDER})`;
    const held = await this.holder.ask(`hold ${this.number} ${child.pid}`);
    // While Node hasn't seen the gate end, its id can't have gone to another program, so the right one is held.
    if (this.ended || child.exitCode !== null || child.signalCode !== null) return 'it ended before it started';
    if (held !== 'ok') return failed(held);
    const joined = await this.holder.ask(`join ${this.number}`);
    if (joined !== 'ok') return failed(joined);
    this.joined = true;
    if (!this.ended) child.stdio[3].write('\n');
    return null;
  }

  // Settles once all its programs are gone, with false when the job was lost before.
  end() {
    this.ended ??= this.endAll();
    return this.ended;
  }

  async endAll() {
    if (!WINDOWS) {
      try { process.kill(-this.child.pid, 'SIGKILL'); } catch { /* already gone */ }
      return true;
    }
    // Before its job is there, the gate is all there is to end.
    if (!this.joined) this.child.kill();
    const answer = await this.holder.ask(`end ${this.number}`);
    this.child.kill();
    if (answer?.startsWith('no')) process.stderr.write(`Could not end all of a session: ${answer.slice(3)}\n`);
    return answer !== null;
  }
}

// Runs in the gate. The program gets the gate's own input and output, and the gate ends with its exit code.
function gate(program, args) {
  if (fs.readSync(3, Buffer.alloc(1)) !== 1) process.exit(1);
  const failed = (error) => {
    fs.writeSync(3, error.code);
    process.exit(1);
  };
  try {
    spawn(program, args, { stdio: 'inherit', windowsHide: true }).on('error', failed).on('exit', (code) => process.exit(code ?? 1));
  } catch (error) { failed(error); }
}

class Runner {
  constructor(timeoutSeconds) {
    this.claude = findClaude();
    this.timeout = timeoutSeconds * 1000;
    this.stopped = null;
    this.model = null;
    this.live = new Set();
    if (WINDOWS) openHolder();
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
      const session = new SessionProgram(program, [...first, ...BASE_ARGS, ...args], { cwd: folder.work, env: sessionEnv(folder, remind) });
      const { child } = session;
      let timer;
      let ending = false;
      let finished = false;
      const end = () => {
        if (ending) return;
        ending = true;
        folder.cut = true;
        session.end();
      };
      const finish = async (code) => {
        if (finished) return;
        finished = true;
        clearTimeout(timer);
        this.live.delete(end);
        for (const pipe of child.stdio) pipe?.destroy();
        if (!ending && code !== 0) stream.problem ??= `it ended with exit code ${code}`;
        this.needBilling(stream);
        // Elsewhere only a session that is cut off is ended: an id proves nothing once its program is gone.
        if ((WINDOWS || ending) && !await session.end() && !ending) stream.problem = NO_HOLDER;
        resolve(stream);
      };
      this.live.add(end);
      session.opened.then((problem) => {
        if (finished || ending) return;
        if (problem) {
          stream.problem = problem;
          return end();
        }
        timer = setTimeout(() => {
          if (ending) return;
          stream.problem = 'it passed the time limit';
          end();
        }, this.timeout);
      });

      let rest = '';
      const take = (line) => {
        if (ending || !line.trim()) return;
        try {
          this.read(stream, line);
          // With every call answered no hook is running, so none is cut off before it writes its log row.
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
        session.end().then(() => finish(code));
      }, 5000).unref());
      child.stdio[3]?.on('data', (error) => { stream.problem = `it could not start (${error})`; });
      child.stdin.end(input);
    });
  }

  // Stops the test when a run may have sent a request and gave no billing report. A request goes out after the opening
  // message, so only a run that ended before that message can't have sent one.
  needBilling(stream) {
    if (!stream.billed && (stream.init || stream.asked || stream.result)) this.stop('a run gave no billing report, so credits can\'t be ruled out.');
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
  closeHolder();
  if (![...closed].some((folder) => folder.cut)) return;
  // A hook of a session that was cut off can still write its log row, which brings the folder back.
  await new Promise((resolve) => setTimeout(resolve, 1000));
  for (const folder of closed) closeFolder(folder);
}

module.exports = {
  CONFIG, Refusal, ResultFile, Runner, answerOf, closeFolder, copySkill, installedParts, listsPonder, loadPonder, loadSet, logRows,
  openFolder, parallelRuns, pickIds, pluginName, pool, readJson, readOptions, setupProblem, start, userPlugins, wholeNumber, withRetry, writeSettings,
};

if (require.main === module) {
  const [use, first, ...others] = process.argv.slice(2);
  if (use === 'guard') guard(first, others[0]);
  if (use === 'gate') gate(first, others);
}
