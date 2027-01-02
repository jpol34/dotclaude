#!/usr/bin/env node
// PreToolUse guard: refuses git merge/rebase/push/pull/worktree whose output is piped,
// because the pipeline's exit code is the last command's, which hides a git failure.
// `git worktree list` only reads, so it may be piped.
const GIT = /\bgit(?:\s+-{1,2}[^\s|;&]+(?:\s+[^\s|;&-][^\s|;&]*)?)*\s+(merge|rebase|push|pull|worktree(?!\s+list(?:\s|$)))\b/;

// A line whose heredoc is data: cat, tee or git commit reads it, and nothing on the line is piped or comes after it.
const DATA_DOC = /^(.*(?:&&|;|"\$\()|)\s*(?:cat|tee|git(?:\s+-C\s+[^\s;&|]+)?\s+commit)\b[^|;&()<`]*<<(-?)\s*(['"]?)([\w.-]+)\3[^|;&()<`]*$/;
// A program that may run the text it is given or a file written earlier in the command.
const RUNNER = /(?:^|[\s;&|(){}`'"=\\/])(?:(?:ba|z|da|k|fi)?sh|pwsh|powershell|cmd|ssh|wsl|su|source|eval|xargs|parallel|node|python[\d.]*|perl|ruby|make)(?:\.exe)?(?=$|[\s;&|(){}`'"])/i;
// The same for `.` and for a program named by a variable or a path.
const RUN_FILE = /(?:^|[\n;&|({`])\s*(?:(?:\w+=\S*|sudo|env|time|nohup|exec|command|then|do|else|if|!)\s+)*(?:\.\s|["']?\$|["']?[^\s;&|()=]*[\\/])/;

const closedQuotes = (text) => !/['"]/.test(text.replace(/"(?:\\[^]|[^"\\])*"|'[^']*'/g, ''));

// The command without the heredoc bodies that are only data. Returns it unchanged when something in it may run one.
function withoutData(command) {
  const lines = command.split(/\r?\n/);
  const kept = [];
  for (let i = 0; i < lines.length; i++) {
    kept.push(lines[i]);
    const doc = lines[i].match(DATA_DOC);
    if (!doc || !closedQuotes([...kept.slice(0, -1), doc[1].replace(/"\$\($/, '')].join('\n'))) continue;
    const [, , dash, quote, delimiter] = doc;
    const end = lines.findIndex((l, k) => k > i && (dash ? l.replace(/^\t+/, '') : l) === delimiter);
    if (end === -1 || (!quote && /\$\(|`/.test(lines.slice(i + 1, end).join('\n')))) continue;
    i = end - 1;
  }
  const rest = kept.join('\n');
  return RUNNER.test(rest) || RUN_FILE.test(rest) ? command : rest;
}

function pipedGit(command) {
  const segments = withoutData(command).replace(/\|\|/g, '\n').split(/&&|;|\n/);
  for (const seg of segments) {
    const stages = seg.split('|');
    for (let i = 0; i < stages.length - 1; i++) {
      const m = stages[i].match(GIT);
      if (m) return m[1];
    }
  }
  return null;
}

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
