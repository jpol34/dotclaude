#!/usr/bin/env node
// Replays the messages in cases.json and counts how often Claude starts ponder by itself.
const fs = require('fs');
const path = require('path');
const {
  CONFIG, Refusal, ResultFile, Runner, answerOf, closeFolder, copySkill, installedParts, listsPonder, loadPonder, loadSet, logRows, openFolder,
  parallelRuns, pickIds, pool, readJson, readOptions, setupProblem, start, wholeNumber, withRetry, writeSettings,
} = require('./session.cjs');

const ARMS = ['reminder', 'skill', 'installed'];
const SPLITS = ['tune', 'held', 'all'];
const REMIND = { reminder: '1', skill: '0' };

function readArguments() {
  const values = readOptions(['arm', 'runs', 'split', 'only', 'resume', 'parallel', 'timeout']);
  const { arm, split = 'all', only, resume } = values;
  if (!ARMS.includes(arm)) throw new Refusal(`--arm must be one of ${ARMS.join(', ')}.`);
  if (!SPLITS.includes(split)) throw new Refusal(`--split must be one of ${SPLITS.join(', ')}.`);
  if (resume !== undefined && only !== undefined) throw new Refusal('--resume covers the whole split, so it takes no --only.');
  return {
    arm, split, only, resume,
    // A case needs two good runs to be decided.
    runs: wholeNumber(values, 'runs', undefined, 2),
    parallel: parallelRuns(values),
    timeout: wholeNumber(values, 'timeout', 300),
  };
}

function checkCase({ before, expect, split }) {
  if (typeof before !== 'string') return 'has no "before" text';
  if (!['ponder', 'direct'].includes(expect)) return 'has a bad "expect"';
  return ['tune', 'held'].includes(split) ? null : 'has a bad "split"';
}

function readPrior(options, version) {
  let prior;
  try { prior = readJson(options.resume); } catch { throw new Refusal(`${options.resume} can't be read.`); }
  if (prior?.kind !== 'trigger' || !Array.isArray(prior.cases)) throw new Refusal(`${options.resume} is not a trigger result.`);
  const now = { version, arm: options.arm, split: options.split, runs: options.runs ?? prior.runs };
  for (const [name, value] of Object.entries(now)) {
    if (prior[name] !== value) throw new Refusal(`the result to resume has ${name} ${prior[name]}, not ${value}.`);
  }
  return prior;
}

// 'fired' or 'not-fired' as soon as the tool calls settle it, else null. Only the first three calls count, and none
// after a refused one.
function decide({ calls, answered, refused }) {
  const at = calls.findIndex((call) => call.name === 'Skill' && call.input?.skill === 'ponder');
  const earlier = calls.slice(0, at < 0 ? 3 : at);
  if (at > 2 || earlier.some((call) => refused.has(call.id))) return 'not-fired';
  if (at < 0) return calls.length < 3 ? null : 'not-fired';
  return earlier.every((call) => answered.has(call.id)) ? 'fired' : null;
}

function proofProblem(stream, folder, kase, setup) {
  const problem = setupProblem(stream);
  if (problem) return problem;
  if (!listsPonder(stream)) return 'its opening message does not list ponder';
  const row = logRows(folder).find((entry) => entry.event === 'message');
  if (!row) return 'its log has no message row';
  if (row.version !== setup.version) return `its hook came from version ${row.version}, not ${setup.version}`;
  const reminded = setup.ponder.remindersOn(setup.env) && setup.ponder.skipReason({ prompt: kase.text }, setup.env) === null;
  return row.reminded === reminded ? null : `the reminder was ${row.reminded ? 'given' : 'missing'}`;
}

// Whether the sessions use the installed ponder. An installed skill wins over a copy in the session's folder, so the
// `reminder` and `skill` arms can only test their own tree beside one of the same version.
function usesInstalled(arm, parts, ponder, version) {
  if (arm === 'installed') return true;
  if (!parts.length) return false;
  if (parts.length === 1) throw new Refusal(`only part of ponder is installed on this machine (${parts[0]}), so it has no version to match ${version}, the one the ${arm} arm tests.`);
  const installed = ponder.ponderVersion(CONFIG);
  if (installed !== version) throw new Refusal(`the ponder installed on this machine is version ${installed}, and would replace version ${version}, the one the ${arm} arm tests.`);
  return true;
}

async function runOnce(runner, kase, setup) {
  const folder = openFolder();
  try {
    if (!setup.live) copySkill(setup.ponder.tree, folder);
    const args = ['--permission-mode', 'auto', '--settings', writeSettings(folder, { policy: 'trigger', hookTree: setup.live ? null : setup.ponder.tree })];
    if (kase.before) {
      const before = path.join(folder.root, 'before.txt');
      fs.writeFileSync(before, kase.before);
      args.push('--append-system-prompt-file', before);
    }
    const stream = await runner.run(folder, args, kase.text, {
      policy: 'trigger', remind: REMIND[setup.arm], settled: (seen) => decide(seen) !== null,
    });
    if (runner.stopped !== null) return null;
    if (stream.problem) throw new Error(stream.problem);
    const unproved = proofProblem(stream, folder, kase, setup);
    if (unproved) throw new Error(unproved);
    if (!runner.sameModel(stream.init.model)) return null;
    const outcome = decide(stream);
    if (outcome) return outcome;
    if (answerOf(stream) === null) throw new Error('it gave no answer');
    return 'not-fired';
  } finally { closeFolder(folder); }
}

const count = (runs, outcome) => runs.filter((run) => run === outcome).length;

async function runCase(runner, kase, setup, row) {
  const next = async () => {
    const { value } = await withRetry(runner, kase.id, () => runOnce(runner, kase, setup));
    if (runner.stopped === null) row.runs.push(value ?? 'error');
  };
  const margin = () => count(row.runs, 'fired') - count(row.runs, 'not-fired');
  const good = () => row.runs.length - count(row.runs, 'error');
  for (let i = 0; i < setup.runs && runner.stopped === null; i++) await next();
  if (good() >= 2 && margin() === 0) await next();
  // A case cut short stays undecided, so that a resumed test runs all of it.
  if (runner.stopped === null && good() >= 2 && margin() !== 0) row.fired = margin() > 0;
}

function tally(rows, caseIds, stopped) {
  const wrong = (expect, among) => among.filter((row) => row.expect === expect && row.fired === (expect === 'direct')).length;
  const decided = (expect) => rows.filter((row) => row.expect === expect && row.fired !== null).length;
  const held = rows.filter((row) => row.split === 'held');
  const misses = wrong('ponder', rows);
  const falseFires = wrong('direct', rows);
  const ponder = decided('ponder');
  const direct = decided('direct');
  const complete = stopped === null && rows.every((row) => row.fired !== null);
  return {
    scope: caseIds.every((id) => rows.some((row) => row.id === id)) ? 'full' : 'partial',
    complete,
    misses,
    falseFires,
    heldMisses: held.length ? wrong('ponder', held) : null,
    heldFalseFires: held.length ? wrong('direct', held) : null,
    missRate: ponder ? misses / ponder : 0,
    falseRate: direct ? falseFires / direct : 0,
    // At most 3 misses and 2 false fires in 20. Without both kinds of case there is nothing to pass.
    pass: complete && ponder > 0 && direct > 0 && misses * 20 <= ponder * 3 && falseFires * 20 <= direct * 2,
  };
}

async function main() {
  const options = readArguments();
  const { arm, split } = options;
  const parts = installedParts();
  if (arm === 'installed' && parts.length < 2) throw new Refusal('ponder is not installed on this machine.');

  const ponder = loadPonder(arm === 'installed');
  const dir = ponder.dataDir();
  const version = ponder.ponderVersion(ponder.tree);
  const live = usesInstalled(arm, parts, ponder, version);
  const all = loadSet(dir, 'cases.json', checkCase);
  const cases = pickIds(all, options.only).filter((kase) => split === 'all' || kase.split === split);
  if (!cases.length) throw new Refusal('no case is left to run.');

  const prior = options.resume === undefined ? null : readPrior(options, version);
  const setup = { arm, live, ponder, version, env: { PONDER_REMIND: REMIND[arm] }, runs: options.runs ?? prior?.runs ?? 3 };
  const rows = cases.map(({ id, expect, split: part }) => {
    const done = prior?.cases.find((row) => row.id === id && row.fired !== null && row.expect === expect && row.split === part);
    return done ?? { id, expect, split: part, fired: null, runs: [] };
  });
  const open = rows.filter((row) => row.fired === null);
  if (prior && !open.length && prior.cases.length === rows.length) throw new Refusal('the result to resume has every case decided.');

  const runner = new Runner(options.timeout);
  await runner.checkBilling();
  if (rows.length > open.length) runner.model = prior.model;

  const output = new ResultFile(dir, `trigger-${arm}-${split}`);
  const save = () => {
    const result = { kind: 'trigger', version, model: runner.model ?? '', arm, split, ...tally(rows, all.map(({ id }) => id), runner.stopped), runs: setup.runs, cases: rows };
    output.save(result);
    return result;
  };
  await pool(runner, open, options.parallel, async (row) => {
    await runCase(runner, cases.find(({ id }) => id === row.id), setup, row);
    if (runner.stopped === null) save();
  });

  const result = save();
  if (runner.stopped !== null) process.stderr.write(`Stopped: ${runner.stopped}\n`);
  const undecided = rows.filter((row) => row.fired === null).map((row) => row.id);
  const verdict = result.complete ? (result.pass ? 'pass' : 'fail') : `incomplete, undecided: ${undecided.join(', ')}`;
  const total = (expect) => rows.filter((row) => row.expect === expect && row.fired !== null).length;
  process.stdout.write(`${verdict}. ${result.misses} of ${total('ponder')} missed, ${result.falseFires} of ${total('direct')} fired falsely. ${output.file}\n`);
  return result.complete ? 0 : 1;
}

start(main);
