#!/usr/bin/env node
// PreToolUse guard: refuses git merge/rebase/push/pull/worktree whose output is piped,
// because the pipeline's exit code is the last command's, which hides a git failure.
const GIT = /\bgit(?:\s+-{1,2}[^\s|;&]+(?:\s+[^\s|;&-][^\s|;&]*)?)*\s+(merge|rebase|push|pull|worktree)\b/;

function pipedGit(command) {
  const segments = command.replace(/\|\|/g, '\n').split(/&&|;|\n/);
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
