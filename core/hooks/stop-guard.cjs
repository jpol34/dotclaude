#!/usr/bin/env node
// UserPromptSubmit hook: a short message containing the word "stop" is a halt,
// whatever else it says ("But no stop" once read as "keep going").
const MAX_LENGTH = 60;

let raw = '';
process.stdin.on('data', (chunk) => { raw += chunk; });
process.stdin.on('end', () => {
  let prompt = '';
  try { prompt = String(JSON.parse(raw).prompt || ''); } catch { process.exit(0); }
  const text = prompt.trim();
  if (text.length === 0 || text.length > MAX_LENGTH || !/\bstop\b/i.test(text)) process.exit(0);
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: {
      hookEventName: 'UserPromptSubmit',
      additionalContext: '[stop guard] This short message contains "stop". Treat it as a halt: make no tool calls this turn, start nothing new, and reply only to confirm you stopped and what state things are in. Resume only when Jordan explicitly says to continue.',
    },
  }));
});
