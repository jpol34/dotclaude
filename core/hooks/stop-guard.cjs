#!/usr/bin/env node
// UserPromptSubmit hook: a short message that tells work to stop is a halt, judged clause by clause
// ("But no stop" once read as "keep going"). It works with Workshop off or broken, and uses the same
// test as Workshop's isHalt in plugin/hooks/prompt.cjs; the two must agree.
// Only messages of 60 characters or fewer count: a longer one that opens with "stop." carries an instruction.
const MAX_LENGTH = 60;

const KEEP_GOING = /\b(?:keep (?:going|working|at it)|carry on|(?:don'?t|do not|never) stop|no need to stop|until i say|when to stop|restart|start (?:over|again))\b/i;
const BARE = /^(?:please )?(stop|halt|pause)(?: (?:please|now|everything|work|this|that))*$/i;
const LEAD = /^(?:(?:ok|okay|no|but|please|just|now|hey|wait|i said|you can|can you|and)\s+)+/i;
const HALT_WORD = /^(stop|halt|pause)\b\s*(.*)$/i;
const MENTION = /^(?:asking|telling|saying|showing|adding|hook|guard|says|text|message|words?|loss|button|only|if|when|unless|once|until|whenever)\b|^(?:it|\w+(?: \w+)?) \w+ing\b/i;
const clauses = (text) => String(text).split(/[.?!,;\r\n]+/).map((c) => c.trim().replace(/\s+/g, ' ')).filter(Boolean);

// Unclear cases lean toward a halt, since a missed stop costs more than one pause.
function isHalt(text) {
  const t = String(text).trim();
  if (t.length === 0 || t.length > MAX_LENGTH || KEEP_GOING.test(t)) return false;
  const parts = clauses(t);
  if (parts.length && BARE.test(parts[0])) return true;
  return parts.some((c) => {
    const m = c.replace(LEAD, '').match(HALT_WORD);
    return Boolean(m) && !MENTION.test(m[2]);
  });
}

let raw = '';
process.stdin.on('data', (chunk) => { raw += chunk; });
process.stdin.on('end', () => {
  let prompt = '';
  try { prompt = String(JSON.parse(raw).prompt || ''); } catch { process.exit(0); }
  if (!isHalt(prompt)) process.exit(0);
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: {
      hookEventName: 'UserPromptSubmit',
      additionalContext: '[stop guard] This short message tells work to stop. Treat it as a halt: make no tool calls this turn, start nothing new, and reply only to confirm you stopped and what state things are in. Resume only when Jordan explicitly says to continue.',
    },
  }));
});
