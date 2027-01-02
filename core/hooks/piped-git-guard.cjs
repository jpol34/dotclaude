#!/usr/bin/env node
// PreToolUse guard: refuses git merge/rebase/push/pull/worktree whose output is piped,
// because the pipeline's exit code is the last command's, which hides a git failure.
// `git worktree list` only reads, so it may be piped.
const VERB = /^(merge|rebase|push|pull|worktree)\b/;

// The guarded verb of a git command in this text, or null. Walks the words once, so long text stays fast.
function gitVerb(text) {
  const words = text.split(/\s+/);
  let after = ''; // What the word before belongs to: 'git' (or an option's value), 'option', or nothing.
  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    const verb = after && w.match(VERB);
    if (verb && !(w === 'worktree' && words[i + 1] === 'list')) return verb[1];
    if (after && /^-[^&]+$/.test(w)) after = 'option';
    else if (/\bgit$/.test(w) || (after === 'option' && /^[^-&][^&]*$/.test(w))) after = 'git';
    else after = '';
  }
  return null;
}

// Programs that run neither the text they are given nor a file. Beside any other, a heredoc is read as commands.
const SAFE = ['cat', 'tee', 'gh', 'cd', 'mkdir', 'echo', 'printf', 'ls', 'head', 'tail', 'wc', 'grep'];
const SAFE_GIT = ['add', 'commit', 'status', 'diff', 'log', 'show', 'push'];

// The program a simple command starts, as `git <verb>` for git, or null when it is not a safe one.
function safeProgram(text) {
  const words = text.trim().split(/[\s<>]+/);
  if (words[0] !== 'git') return SAFE.includes(words[0]) ? words[0] : null;
  const verb = words[words[1] === '-C' ? 3 : 1];
  return SAFE_GIT.includes(verb) ? `git ${verb}` : null;
}

const safeCode = (code) => code.split(/[;&|()`]/).every((c) => !c || !c.trim() || safeProgram(c));
const closedQuotes = (text) => !/['"]/.test(text.replace(/"[^"]*"|'[^']*'/g, ''));

// The command without its heredoc bodies when each is only data: read by cat, tee or git commit, also as
// `"$(cat <<'EOF'`, in a command that starts only safe programs. Anything less plain returns the command unchanged.
function withoutData(command) {
  if (!command.includes('<<')) return command;
  const lines = command.split(/\r?\n/);
  const kept = [];
  let code = ''; // The line's commands, after those of the line whose quotes the last body was in.
  let inQuotes = false; // The body before this line was in `"$(...)"`.
  for (let i = 0; i < lines.length; i++) {
    if (!inQuotes && !lines[i].trim()) continue;
    kept.push(lines[i]);
    let line = lines[i].replace(/\d?>&\d/g, ' ');
    if (inQuotes) {
      if (!line.startsWith(')"')) return command;
      line = line.slice(2);
      inQuotes = false;
    }
    if (/\\|\s#/.test(line)) return command;
    const at = line.indexOf('<<');
    if (at === -1) {
      if (!closedQuotes(line) || !safeCode(code + line)) return command;
      code = '';
      continue;
    }
    const doc = line.slice(at + 2).match(/^(-?)[ \t]*(['"]?)([\w.-]+)\2(?=[\s>]|$)([^|;&()<`]*)$/);
    if (!doc) return command;
    const [, dash, quote, delimiter, tail] = doc;
    const reader = line.slice(0, at).split(/[;&|(`]/).pop();
    let before = line.slice(0, at - reader.length);
    if (!['cat', 'tee', 'git commit'].includes(safeProgram(reader))) return command;
    inQuotes = before.endsWith('"$(');
    if (inQuotes) before = before.slice(0, -3);
    if (![before, reader, tail].every(closedQuotes)) return command;
    code += before;
    if (inQuotes) code += 'text';
    else if (safeCode(code)) code = '';
    else return command;

    let end = i + 1;
    while (end < lines.length && (dash ? lines[end].replace(/^\t+/, '') : lines[end]) !== delimiter) {
      if (!quote && /\$\(|`|\\/.test(lines[end])) return command;
      end++;
    }
    if (end === lines.length) return command;
    kept.push(lines[end]);
    i = end;
  }
  return inQuotes ? command : kept.join('\n');
}

function pipedVerb(command) {
  const segments = command.replace(/\|\|/g, '\n').split(/&&|;|\n/);
  for (const seg of segments) {
    if (!seg.includes('git')) continue;
    const stages = seg.split('|');
    for (let i = 0; i < stages.length - 1; i++) {
      const verb = gitVerb(stages[i]);
      if (verb) return verb;
    }
  }
  return null;
}

const pipedGit = (command) => pipedVerb(command) && pipedVerb(withoutData(command));

function main(raw) {
  let command = '';
  try { command = String(JSON.parse(raw).tool_input?.command ?? ''); } catch { return 0; }
  const verb = pipedGit(command);
  if (!verb) return 0;
  process.stderr.write(`BLOCKED by piped-git-guard: 'git ${verb}' is piped, which hides its exit code; run it unpiped and check the exit code directly.\n`);
  return 2;
}

if (require.main === module) {
  let raw = '';
  process.stdin.on('data', (d) => { raw += d; });
  process.stdin.on('end', () => process.exit(main(raw)));
}
module.exports = { pipedGit };
