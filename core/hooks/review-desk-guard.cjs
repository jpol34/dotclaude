#!/usr/bin/env node
// PreToolUse hook on the shells, WebFetch and the browser and desktop tools: keeps Claude off Kurrent's review page and
// away from the commands that decide for Jordan. It refuses an address on port 8750 of this PC or on a host that ends in
// .ts.net, and a command that runs kurrent with review settle, proof approve, proof withdraw or desk open, that runs
// kurrent-desk or the desktop shortcut, or that reaches port 8750.
// It reads a command as the shell would, so a search, a path or a commit message that holds the words passes.
// Not covered: a script that calls the store's functions or writes to the database; a command inside a script file; a
// command put together from pieces, which includes an alias and a port or a name in a variable; a click by a browser or
// desktop tool in a window where the page is already open; a browser tool under a name the registration does not list; a
// program that is not Claude.
const fs = require('fs');

const PORT = '8750';
const DECISIONS = [['review', 'settle'], ['proof', 'approve'], ['proof', 'withdraw'], ['desk', 'open']];

// The part of a web address that names the host, with or without the scheme. Browsers take any number of slashes, both ways.
const AUTHORITY = /(?:https?:[\\/]*|(?<![\w:\\/])[\\/]{2,})([^\s"'`<>\\/?#]+)/gi;
// The same without what follows it in running text, such as a bracket or a comma.
const HOST_IN_TEXT = /^(?:.*@)?(?:\[[^\]]*\]|[^\x00-\x2c\x2f\x3a-\x40\x5b-\x5e\x60\x7b-\x7f]+)(?::\d*)?/;
// The host of a string that is an address as a whole. An address bar adds the scheme.
const WHOLE = /^(?:https?:[\\/]*)?([^\\/?#]+)/i;
const LOCAL = String.raw`(?:localhost|127\.0\.0\.1|\[?::1\]?)`;
const LOCAL_WITH_PORT = new RegExp(String.raw`(?<![\w.-])${LOCAL}:${PORT}(?!\d)`, 'i');
const LOCAL_HOST = new RegExp(`^${LOCAL}$`, 'i');
const PORT_OPTION = /^-(?:p|-?[\w-]*port)$/i;
const PORT_WITH_OPTION = new RegExp(`^-(?:p|-?[\\w-]*port[:=])${PORT}$`, 'i');
const SOCKET = new RegExp(String.raw`${LOCAL}['"]?\s*,\s*['"]?${PORT}(?!\d)`, 'i');
const DEVICE = new RegExp(String.raw`^/dev/(?:tcp|udp)/${LOCAL}/${PORT}$`, 'i');

const DESKTOP_TOOL = /^mcp__(?:computer-use|windows-mcp|remote-devices)__|(?:^|__)computer$/;
const ADDRESS_FIELD = /ur[il]s?$/i;
const COMMAND_FIELD = /^(?:command|script)$/i;

const KURRENT = /(?:^|[\\/])kurrent(?:\.(?:exe|cmd|bat|ps1|py))?$|^(?:-m)?kurrent(?:\.\w+)+$|^-mkurrent$|(?:^|[\\/])kurrent[\\/]cli(?:[\\/]__\w+__\.py)?$/i;
const DESK = /(?:^|[\\/])(?:kurrent-desk(?:\.(?:exe|cmd|bat))?|review desk(?:\.lnk)?)$/i;

const set = (names) => new Set(names.split(' '));
// Their arguments are text or files, and they start nothing.
const TEXT_TOOLS = set('echo printf grep egrep fgrep rg ag ack findstr select-string sls git gh cat head tail less more ls dir sed awk wc diff ' +
  'sort jq test [ [[ man which where type get-command gcm get-content gc set-content add-content out-file new-item get-childitem gci ' +
  'write-host write-output write-error netstat ss tailscale');
// Of these, the ones whose output can hold a word of their arguments that no file or command gave them.
const PRINTERS = set('echo printf write-output write-host sed awk jq');
// They run the command in their arguments.
const WRAPPERS = set('env sudo time timeout nohup nice setsid stdbuf winpty command builtin exec xargs');
const WRAPPER_OPTION_WITH_VALUE = /^-[IdaLPsnEukg]$/;
// They take a host and a port as separate words.
const CONNECTORS = set('nc ncat netcat telnet test-netconnection tnc');
const POSIX_SHELLS = set('bash sh zsh dash');
const POWERSHELLS = set('pwsh powershell');
const INTERPRETERS = set('python pythonw python3 py node deno bun perl ruby');
const START = set('start start-process saps');
const OPENERS = set('start start-process saps explorer rundll32 invoke-item ii xdg-open msedge chrome firefox brave opera iexplore');
const LAUNCHERS = new Set([...POSIX_SHELLS, ...POWERSHELLS, ...INTERPRETERS, ...OPENERS,
  ...set('env sudo time timeout nohup nice setsid stdbuf winpty command builtin exec call xargs parallel watch uvx pipx npx cmd wsl ssh')]);
const EVALUATORS = set('eval iex invoke-expression');
const INNER = new Set([...POSIX_SHELLS, ...POWERSHELLS, ...INTERPRETERS, ...EVALUATORS, ...set('cmd ssh wsl')]);
const PREFIX = /^(?:if|then|else|elif|do|while|until|!|\{)$/;
// Code in another language that starts a program or calls kurrent's own entry point.
const STARTS_PROGRAM = /\b(?:subprocess|popen|system|startfile|spawn\w*|exec\w*|check_output|check_call)\b/i;
const CALLS_KURRENT = /\b(?:from|import)\s+kurrent\b|\bkurrent\.\w|['"]kurrent['"]/i;
// Code in another language that can open an address.
const OPENS_ADDRESS = /urllib|urlopen|urlretrieve|requests|httpx|aiohttp|https?\.(?:get|post|request|client)|HTTPConnection|['"](?:node:)?(?:https?|net)['"]|axios|undici|\bgot\b|fetch|goto|navigate|webbrowser|socket|connect|playwright|selenium|webdriver|puppeteer|LWP|HTTP::|Net::|open-uri|curl|wget/i;
// PowerShell that compares or changes text, or that reads or writes a file.
const TEXT_OPERATOR = /^-[ic]?(?:replace|split|join|match|notmatch|like|notlike|eq|ne|contains|notcontains|in|notin)$/i;
const TEXT_METHOD = /\.(?:replace|split|contains|startswith|endswith|indexof)$/i;
const TEXT_CLASS = /^\[(?:(?:System\.)?IO\.(?:File|Path|Directory)|regex|string)\]::\w+$/i;

const PAGE = 'page';
const DECIDES = 'decides';
const OPENS = 'opens';
const REASONS = {
  [PAGE]: "this call reaches Kurrent's review page (port 8750 or a .ts.net host), which only Jordan opens. A test server of your own can use any other port.",
  [DECIDES]: 'review settle, proof approve, proof withdraw and desk open are for Jordan alone. Tell Jordan what waits; proof audit and desk status are allowed.',
  [OPENS]: "this call opens Kurrent's review page, which only Jordan does. kurrent desk start, stop and status are allowed.",
};

function isPage(authority) {
  let url;
  // Brings every spelling of a host that a browser takes to one form, 0x7f.1 for example.
  try { url = new URL(`http://${authority}`); } catch { return false; }
  const host = url.hostname.replace(/\.+$/, '');
  if (host.endsWith('.ts.net')) return true;
  return url.port === PORT && (host === '127.0.0.1' || host === '[::1]' || host === '[::ffff:7f00:1]' || /(?:^|\.)localhost$/.test(host));
}

const isPageAsWhole = (text) => isPage(WHOLE.exec(text.trim())?.[1] ?? '');

function textHoldsPage(text) {
  const spellings = new Set([
    text,
    // Browsers drop these inside an address.
    text.replace(/[\t\r\n]/g, ''),
    text.replace(/%([0-7][0-9a-f])/gi, (_, code) => String.fromCharCode(parseInt(code, 16))),
  ]);
  return [...spellings].some((spelling) => [...spelling.matchAll(AUTHORITY)]
    .some(([, authority]) => isPage(authority) || isPage(HOST_IN_TEXT.exec(authority)?.[0] ?? '')));
}

// Splits shell text into its commands, those inside substitutions included. Each has its words, the texts it gets on
// stdin, the targets of its redirections and the command that is piped into it.
function readCommands(text, ps) {
  const commands = [];
  let at = 0;

  // The words of a command inside another one that can be in its output. A search does not print the address it looks for.
  function printed(words, inner) {
    const isPrinted = inner.some((command) => command.words.some(wordReachesPage) && PRINTERS.has(nameOf(programWords(command)[0])));
    return isPrinted ? words : words.filter((word) => !wordReachesPage(word));
  }

  function substitution() {
    at += 2;
    const before = commands.length;
    const words = readList(')');
    return printed(words, commands.slice(before)).join('/');
  }

  function backticks() {
    const end = /(?:[^\\`]|\\[\s\S])*/y;
    end.lastIndex = ++at;
    const code = end.exec(text)[0];
    at += code.length + 1;
    const inner = readCommands(code.replace(/\\([\\`$])/g, '$1'), false);
    commands.push(...inner);
    return printed(inner.flatMap((command) => command.words), inner).join('/');
  }

  function braces() {
    let value = '${';
    for (at += 2; at < text.length && text[at] !== '}';) {
      if (text.startsWith('$(', at)) value += substitution();
      else if (text.startsWith('${', at)) value += braces();
      else value += text[at++];
    }
    at++;
    return `${value}}`;
  }

  // Text in which substitutions still run, up to what isEnd finds.
  function expanding(isEnd) {
    let value = '';
    while (at < text.length && !isEnd()) {
      const char = text[at];
      if (char === (ps ? '`' : '\\') && at + 1 < text.length) {
        const next = text[at + 1];
        if (!ps && !/[$`"\\\n]/.test(next)) value += char;
        if (next !== '\n') value += next;
        at += 2;
      } else if (text.startsWith('$(', at)) value += substitution();
      else if (text.startsWith('${', at)) value += braces();
      else if (char === '`') value += backticks();
      else { value += char; at++; }
    }
    return value;
  }

  function doubleQuoted() {
    at++;
    let value = '';
    for (;;) {
      value += expanding(() => text[at] === '"');
      at++;
      if (!ps || text[at] !== '"') return value;
      value += '"';
      at++;
    }
  }

  function singleQuoted() {
    const string = ps ? /'((?:[^']|'')*)'?/y : /'([^']*)'?/y;
    string.lastIndex = at;
    const [whole, value] = string.exec(text);
    at += whole.length;
    return ps ? value.replace(/''/g, "'") : value;
  }

  function hereString() {
    const quote = text[at + 1];
    at = text.indexOf('\n', at) + 1 || text.length;
    const end = text.indexOf(`\n${quote}@`, at - 1);
    const stop = end < 0 ? text.length : end;
    const value = quote === "'" ? text.slice(at, stop) : expanding(() => at >= stop);
    at = Math.max(at, stop + 3);
    return value;
  }

  function hereDocument({ mark, quoted, indented }) {
    const start = at;
    let end = text.length;
    let after = text.length;
    for (let line = at; line < text.length;) {
      const next = text.indexOf('\n', line) + 1 || text.length + 1;
      const content = text.slice(line, next - 1).replace(/\r$/, '');
      if ((indented ? content.replace(/^\t+/, '') : content) === mark) { end = line; after = next; break; }
      line = next;
    }
    const body = text.slice(start, end);
    if (!quoted) expanding(() => at >= end);
    at = Math.min(after, text.length);
    return body;
  }

  // Returns the words of the list, for a word that is put together from them.
  function readList(close) {
    const all = [];
    const waiting = [];
    let command;
    let word;
    let raw;
    let from = null;
    let target = false;
    let onStdin = false;
    const fresh = () => { command = { words: [], stdin: [], targets: [], from: null, ps }; };
    const add = (value, typed = value) => { word = (word ?? '') + value; raw = (raw ?? '') + typed; };
    const endWord = () => {
      if (word === undefined) return;
      if (target) command.targets.push(word);
      else if (onStdin) command.stdin.push(word);
      else {
        // Bash drops the backslashes of a Windows path without quotes. Such a path still shows what was meant.
        const value = KURRENT.test(raw) || DESK.test(raw) ? raw : word;
        command.words.push(value);
        all.push(value);
      }
      word = raw = undefined;
      target = onStdin = false;
    };
    const endCommand = (isPipe = false) => {
      endWord();
      if (!command.words.length && !command.stdin.length && !command.targets.length) return;
      command.from = from;
      from = isPipe ? command : null;
      commands.push(command);
      const last = command;
      fresh();
      return last;
    };
    fresh();
    while (at < text.length) {
      const char = text[at];
      const next = text[at + 1];
      if (char === close) { at++; break; }
      if (char === '\n') {
        at++;
        endWord();
        for (const document of waiting.splice(0)) document.command.stdin.push(hereDocument(document));
        endCommand();
      } else if (/\s/.test(char)) { endWord(); at++; }
      else if (char === '#' && word === undefined) at = text.indexOf('\n', at) < 0 ? text.length : text.indexOf('\n', at);
      else if (ps && char === '<' && next === '#') at = text.indexOf('#>', at) < 0 ? text.length : text.indexOf('#>', at) + 2;
      else if (char === "'") add(singleQuoted());
      else if (char === '"') add(doubleQuoted());
      else if (ps && char === '@' && /^@['"][ \t]*\r?\n/.test(text.slice(at, at + 40))) add(hereString());
      else if (!ps && char === '$' && next === "'") {
        const string = /\$'((?:[^\\']|\\[\s\S])*)'?/y;
        string.lastIndex = at;
        const [whole, value] = string.exec(text);
        at += whole.length;
        add(value.replace(/\\n/g, '\n').replace(/\\([\\'"])/g, '$1'));
      } else if (char === '$' && next === '(') add(substitution());
      else if (char === '$' && next === '{') add(braces());
      else if (!ps && char === '`') add(backticks());
      else if (char === (ps ? '`' : '\\')) {
        const isLineEnd = /^\r?\n/.exec(text.slice(at + 1, at + 3));
        if (isLineEnd) at += 1 + isLineEnd[0].length;
        else { add(next ?? '', char + (next ?? '')); at += 2; }
      } else if (!ps && text.startsWith('<<<', at)) { endWord(); onStdin = true; at += 3; }
      else if (!ps && text.startsWith('<<', at)) {
        endWord();
        const [whole, dash, one, two, bare] = /^<<(-?)[ \t]*(?:'([^'\n]*)'|"([^"\n]*)"|([^\s;&|<>()]*))/.exec(text.slice(at, at + 1000));
        waiting.push({ command, mark: one ?? two ?? bare.replace(/\\/g, ''), quoted: bare === undefined || bare.includes('\\'), indented: dash !== '' });
        at += whole.length;
      } else if (char === '>' || char === '<' || (char === '&' && next === '>')) {
        if (/^(?:\d+|\*)$/.test(word ?? '')) word = raw = undefined;
        endWord();
        at += /^&?[<>]+[&|]?/.exec(text.slice(at, at + 5))[0].length;
        target = true;
      } else if (char === '|') {
        const isOr = next === '|';
        endCommand(!isOr);
        at += isOr || next === '&' ? 2 : 1;
      } else if (char === '(' || (ps && char === '@' && next === '(')) {
        const method = ps ? /[.:](\w+)$/.exec(word ?? '')?.[1] : undefined;
        endWord();
        target = false;
        at += char === '@' ? 2 : 1;
        const before = commands.length;
        const words = readList(')');
        if (method && commands.length > before) commands.at(-1).argumentsOf = { method, owner: command };
        const inner = ps && !method ? printed(words, commands.slice(before)) : words;
        // In PowerShell, brackets at the start give the program's name, and later ones give arguments.
        if (ps && !command.words.length) { if (inner.length) add(inner.join('/')); endWord(); } else if (ps) { command.words.push(...inner); all.push(...inner); }
      } else if (/[;&)]/.test(char) || (ps && /[{}]/.test(char))) { endCommand(); at++; }
      else if (ps && char === ',') { endWord(); at++; }
      else { add(char); at++; }
    }
    endCommand();
    return all;
  }

  while (at < text.length) readList();
  return commands;
}

const nameOf = (word = '') => word.replace(/^.*[\\/]/s, '').replace(/\.(?:exe|cmd|bat|com)$/i, '').replace(/^(python|py)[\d.]+$/i, '$1').toLowerCase();

// The words from the program's name on, without assignments and keywords before it.
function programWords(command) {
  const words = [...command.words];
  while (words.length) {
    if (PREFIX.test(words[0])) words.shift();
    else if (words[1] === '=') words.splice(0, 2);
    else if (command.ps && /^\$[\w:]+\+?=/.test(words[0])) {
      words[0] = words[0].replace(/^[^=]*=/, '');
      if (!words[0]) words.shift();
    } else if (!command.ps && /^\w+\+?=/.test(words[0])) words.shift();
    else break;
  }
  return words;
}

// An option may take the next word, as --agent does.
const DECISION = new RegExp(`^OPTIONS(?:${DECISIONS.map(([group, verb]) => `${group}\\0OPTIONS${verb}`).join('|')})(?:\\0|$)`
  .replaceAll('OPTIONS', '(?:-[^\\0]*\\0(?:(?!-)[^\\0]*\\0)?)*'));

// With --help the command prints its usage and decides nothing. A ; ends the command of find -exec.
function isDecision(words) {
  if (!DECISION.test(words.join('\0'))) return false;
  const end = words.findIndex((word) => word === ';');
  return !(end < 0 ? words : words.slice(0, end)).some((word) => word === '--help' || word === '-h');
}

function decides(words, isAnywhere) {
  // A variable as the program can hold kurrent.
  if (/^\$/.test(words[0]) && isDecision(words.slice(1))) return true;
  return words.some((word, index) => (index === 0 || isAnywhere) && KURRENT.test(word) && isDecision(words.slice(index + 1)));
}

// The place of the text tool that the words run, also behind wrappers such as timeout, or -1.
function textToolAt(words) {
  for (let at = 0; at < words.length;) {
    const name = nameOf(words[at]);
    if (name === 'find') {
      const isText = words.every((word, index) => index <= at || !/^-(?:exec|ok)(?:dir)?$/.test(word) || textToolAt(words.slice(index + 1)) >= 0);
      return isText ? at : -1;
    }
    if (name === 'command' && /^-[vV]$/.test(words[at + 1])) return at;
    if (TEXT_TOOLS.has(name)) return name === 'tailscale' && words[at + 1] === 'nc' ? -1 : at;
    if (!WRAPPERS.has(name)) return -1;
    for (at++; /^-|^\w+=|^\d+(?:\.\d+)?[smhd]?$/.test(words[at] ?? '');) at += WRAPPER_OPTION_WITH_VALUE.test(words[at]) ? 2 : 1;
  }
  return -1;
}

// The arguments of a method open nothing themselves, unless one of them calls another method.
const isPlainArguments = (words) => words.every((word) => !/^\[.*\]::\w|^\.\w+$|^\$.*\.\w+$/.test(word) || TEXT_CLASS.test(word) || TEXT_METHOD.test(word));
const isTextExpression = ([start = '', next = '']) => TEXT_CLASS.test(start) || (/^\$/.test(start) && TEXT_METHOD.test(start)) ||
  (!wordReachesPage(start) && (TEXT_OPERATOR.test(next) || /^\.\w+$/.test(next) && TEXT_METHOD.test(next)));

const quoted = (word) => (/\s/.test(word) ? `"${word}"` : word);
const posixQuoted = (word) => (/\s/.test(word) ? `'${word.replace(/'/g, "'\\''")}'` : word);

// The place of the first word that is neither an option nor the value of one, or -1.
function argumentAt(words, valuesOf) {
  let at = 0;
  while (at < words.length && /^[-+]/.test(words[at])) at += 1 + valuesOf(words[at]);
  return at < words.length ? at : -1;
}
// -euo takes one value, and so does each o and O of a group.
const shellValues = (option) => (/^--?(?:rcfile|init-file)$/.test(option) ? 1 : /^[-+]\w/.test(option) ? option.replace(/[^o]/gi, '').length : 0);
const interpreterValues = (option) => (/^(?:-[WXr]|--(?:require|import|loader))$/.test(option) ? 1 : 0);

// The code that a shell gets in its arguments, and whether that code is for PowerShell.
function innerCode(name, rest) {
  const from = (index) => (index === rest.length - 1 ? rest[index] : rest.slice(index).map(quoted).join(' '));
  if (name === 'eval') return { code: rest.join(' '), ps: false };
  if (name === 'iex' || name === 'invoke-expression') return { code: rest.filter((word) => !/^-c\w*$/i.test(word)).join(' '), ps: true };
  if (name === 'ssh') return { code: rest.join(' '), ps: false };
  // wsl hands on its arguments with their quotes, and a single one as a command line.
  if (name === 'wsl') return { code: `${rest.join(' ')}\n${rest.map(posixQuoted).join(' ')}`, ps: false };
  if (name === 'cmd') {
    const index = rest.findIndex((word) => /^\/{1,2}[ckr]$/i.test(word));
    return index < 0 ? null : { code: from(index + 1), ps: true };
  }
  if (POSIX_SHELLS.has(name)) {
    const index = argumentAt(rest, shellValues);
    const options = index < 0 ? rest : rest.slice(0, index);
    return options.some((word) => /^-\w*c\w*$/.test(word)) ? { code: rest[index] ?? '', ps: false } : null;
  }
  if (POWERSHELLS.has(name)) {
    for (let index = 0; index < rest.length; index++) {
      const option = /^(?:--?|\/)([a-z]+)$/i.exec(rest[index])?.[1].toLowerCase();
      if (option === undefined) return /\.ps1$/i.test(rest[index]) ? null : { code: rest.slice(index).join(' '), ps: true };
      if ('file'.startsWith(option)) return null;
      if ('command'.startsWith(option) || option === 'commandwithargs' || option === 'cwa') return { code: rest.slice(index + 1).join(' '), ps: true };
      if (option === 'ec' || 'encodedcommand'.startsWith(option)) return { code: Buffer.from(rest[index + 1] ?? '', 'base64').toString('utf16le'), ps: true };
      if (/^(?:ep|ex|w|config|custom|settings|o|i|v|psc)/.test(option)) index++;
    }
  }
  return null;
}

const codeHoldsPage = (code) => textHoldsPage(code) || LOCAL_WITH_PORT.test(code) || SOCKET.test(code);

function checkCode(code) {
  const startsProgram = STARTS_PROGRAM.test(code);
  if ((startsProgram || OPENS_ADDRESS.test(code)) && codeHoldsPage(code)) return PAGE;
  if (!startsProgram && !(/\bmain\b/.test(code) && CALLS_KURRENT.test(code))) return null;
  if (/\breview desk\.lnk\b/i.test(code)) return OPENS;
  const words = code.split(/[\s'"`,;()[\]]+/).filter(Boolean);
  // Words of the code can stand between the name and the arguments, as in: from kurrent.cli import main.
  const at = words.findIndex((word) => KURRENT.test(word));
  if (at >= 0 && words.some((_, index) => index > at && DECISION.test(words.slice(index, index + 9).join('\0')))) return DECIDES;
  return words.some((word) => DESK.test(word)) ? OPENS : null;
}

function wordReachesPage(word) {
  return !/\s/.test(word.trim()) && (isPageAsWhole(word) || textHoldsPage(word) || LOCAL_WITH_PORT.test(word));
}

// A local host and the port as separate words. The same number as another option's value is no port.
function reachesByHostAndPort(words, isLauncher) {
  const isHost = (word = '') => LOCAL_HOST.test(word.replace(/^-[\w-]+[:=]/, ''));
  if (!words.some(isHost)) return false;
  const isConnector = words.some((word, index) => (index === 0 || isLauncher) && CONNECTORS.has(nameOf(word)));
  return words.some((word, index) => PORT_WITH_OPTION.test(word) ||
    (word === PORT && (isConnector || PORT_OPTION.test(words[index - 1] ?? '') || (index > 0 && isHost(words[index - 1])))));
}

// The method's own command judges an address among its arguments.
function checkArguments(words, { method, owner }) {
  if (isTextExpression(programWords(owner))) return null;
  if (/^(?:start|run|exec|shellexecute)$/i.test(method) && decides(words.flatMap((word) => word.split(/\s+/)), true)) return DECIDES;
  return words.some((word) => DESK.test(word)) ? OPENS : null;
}

function checkCommand(command, isTyped) {
  if (command.targets.some((target) => DEVICE.test(target))) return PAGE;
  const words = programWords(command);
  const name = nameOf(words[0]);
  const rest = words.slice(1);
  if (textToolAt(words) >= 0 || (command.ps && isTextExpression(words))) return null;
  if (command.argumentsOf && isPlainArguments(words)) return checkArguments(words, command.argumentsOf);

  const isLauncher = LAUNCHERS.has(name) || rest.includes('run') || rest.includes('-exec');
  const onStdin = [...command.stdin];
  let piped = [];
  if (command.from) {
    piped = programWords(command.from);
    onStdin.push(...command.from.stdin, piped.slice(textToolAt(piped) + 1).join(' '));
  }
  let inlineCode;
  // A shell or interpreter can come after a launcher or a script: env bash -c, bash run.sh python -c.
  for (let at = 0; at < (isTyped && !isLauncher ? 1 : words.length); at++) {
    const inner = nameOf(words[at]);
    if (!INNER.has(inner)) continue;
    const innerWords = words.slice(at + 1);
    const getsStdin = at === 0 || isLauncher;
    if (INTERPRETERS.has(inner)) {
      const script = argumentAt(innerWords, interpreterValues);
      // Python's -W and -X take the rest of the word as their value.
      const isPython = inner.startsWith('py');
      const option = innerWords.findIndex((word) => /^(?:-\w*[ce]|--eval|-p|--print|eval)$/.test(word) && !(isPython && /^-[WX]/.test(word)));
      const module = innerWords.findIndex((word) => /^-m/.test(word));
      const dash = innerWords.indexOf('-');
      const isScript = script >= 0 && !(dash >= 0 && dash < script);
      const isInline = option >= 0 && (module < 0 || option < module);
      const code = isInline ? [innerWords[option + 1] ?? ''] : isScript || !getsStdin ? [] : onStdin;
      for (const text of code) { const found = checkCode(text); if (found) return found; }
      // An option after the script's name belongs to the script, or to a shell that the script starts.
      if (isInline && (script < 0 || option <= script)) { inlineCode = innerWords[option + 1]; break; }
      continue;
    }
    const code = innerCode(inner, innerWords);
    const isRemote = inner === 'ssh' || inner === 'wsl';
    if (code) {
      const found = checkShell(code.code, code.ps, isTyped);
      if (found) return found;
    }
    if (getsStdin && inner !== 'eval' && (!code?.code || code.code === '-' || isRemote)) {
      for (const text of onStdin) { const found = checkShell(text, !POSIX_SHELLS.has(inner) && !isRemote, isTyped); if (found) return found; }
    }
    // After the first word an evaluator can be an ordinary argument, so the checks below still count.
    if (!code || (at > 0 && EVALUATORS.has(inner))) continue;
    if (isRemote) break;
    // The words of the code are not arguments of the shell.
    return null;
  }

  // Start-Process takes the program and its arguments in any order, and several arguments in one text.
  const started = words.findIndex((word) => START.has(nameOf(word)));
  const flat = started < 0 || !(started === 0 || isLauncher) ? null : words.slice(started + 1).flatMap((word) => word.split(/[\s'"]+/)).filter(Boolean);
  if (decides(words, !isTyped || isLauncher) || (flat && decides([...flat, ...flat], true))) return DECIDES;
  if (words.some((word, index) => (index === 0 || isLauncher) && DESK.test(word))) return OPENS;
  if (OPENERS.has(name) && piped.some((word) => DESK.test(word))) return OPENS;
  if (command.words.some((word) => word !== inlineCode && wordReachesPage(word))) return PAGE;
  if (OPENERS.has(name) && words.some(textHoldsPage)) return PAGE;
  return reachesByHostAndPort(words, isLauncher) ? PAGE : null;
}

// Code can hold code that is read on its own as well, so each text is read once: otherwise every eval doubles the time.
const answers = new Map();

// isTyped: the text is typed by keys, so only a command at its start counts.
function checkShell(text, ps, isTyped = false) {
  const key = `${Boolean(ps)} ${Boolean(isTyped)} ${text}`;
  if (!answers.has(key)) answers.set(key, readShell(text, ps, isTyped));
  return answers.get(key);
}

function readShell(text, ps, isTyped) {
  for (const command of readCommands(text, ps)) {
    const found = checkCommand(command, isTyped);
    if (found) return found;
  }
  return null;
}

// desktop: the text goes to a tool that can reach an address bar or a terminal. field: the name of the field that holds it.
function checkValue(value, desktop, field = '') {
  if (Array.isArray(value)) return first(value, (item) => checkValue(item, desktop, field));
  if (value !== null && typeof value === 'object') {
    const inStep = desktop || ('input' in value && DESKTOP_TOOL.test(value.name));
    return first(Object.entries(value), ([name, item]) => (textHoldsPage(name) ? PAGE : checkValue(item, inStep, name)));
  }
  if (typeof value !== 'string') return null;
  // Elsewhere a string that is only a host, such as a form value or a search, opens nothing.
  if ((desktop || ADDRESS_FIELD.test(field)) && isPageAsWhole(value)) return PAGE;
  if (desktop) {
    if (DESK.test(value.trim())) return OPENS;
    const isCommand = COMMAND_FIELD.test(field);
    const found = checkShell(value, true, !isCommand) ?? checkShell(value, false, !isCommand);
    if (found === DECIDES || found === OPENS || (found && isCommand)) return found;
    // A command was read as the shell reads it, so an address that it only mentions passes.
    if (isCommand) return null;
  }
  if (textHoldsPage(value)) return PAGE;
  // Steps can arrive as JSON inside a string.
  if (!/^\s*[[{]/.test(value)) return null;
  let steps;
  try { steps = JSON.parse(value); } catch { return null; }
  return checkValue(steps, desktop, field);
}

function first(items, check) {
  for (const item of items) { const found = check(item); if (found) return found; }
  return null;
}

function refusal() {
  const unread = 'the input of this call could not be read.';
  let input;
  let tool;
  try { ({ tool_input: input, tool_name: tool } = JSON.parse(fs.readFileSync(0, 'utf8'))); } catch { return unread; }
  if (!input || typeof input !== 'object' || typeof tool !== 'string') return unread;
  if (tool === 'Bash' || tool === 'PowerShell') {
    if (typeof input.command !== 'string') return unread;
    return REASONS[checkShell(input.command, tool === 'PowerShell')];
  }
  if (tool === 'WebFetch') {
    if (typeof input.url !== 'string') return unread;
    return REASONS[checkValue(input.url, false, 'url')];
  }
  return REASONS[checkValue(input, DESKTOP_TOOL.test(tool))];
}

let reason;
// Claude Code lets the call through when a hook ends with any other error code than 2.
try { reason = refusal(); } catch { reason = 'this call could not be checked.'; }
if (reason) {
  process.exitCode = 2;
  fs.writeSync(2, `BLOCKED by review-desk-guard: ${reason}\n`);
}
