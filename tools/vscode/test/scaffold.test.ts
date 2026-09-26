// The scaffold engine: the one build decision, the overwrite offer, and what a
// write reports.
//
// Exit 70 is every refusal the CLI makes, so the offer to overwrite has to be
// keyed on the collision guard's own sentence — anything else sent a refusal
// like "Create it with `frx add-package models`" round the "already exists.
// Overwrite?" modal and back through `--force`.
import { stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import queries = require('../src/queries');
import scaffold = require('../src/scaffold');
import { OVERWRITE_HINT } from '../src/generated/contract';
import type { RunResult } from '../src/frx';

const inv = { cmd: 'frx', baseArgs: [], label: 'frx', source: 'installed' as const };

/** What a writing command prints on stdout with `--json`, once it has applied. */
function applied(changes: unknown[], build?: unknown): string {
  return JSON.stringify({ command: 'add-model', applied: true, changes, ...(build ? { build } : {}) });
}

const USER = { op: 'create', path: '/p/models/lib/user.dart', diff: '' };

/** Events in the order they happened: each run's arguments, and each question. */
function scriptRuns(answers: RunResult[]): { runs: string[][]; events: string[] } {
  const runs: string[][] = [];
  const events: string[] = [];
  stub(frx, 'runWithProgress', async (_t: string, _i: unknown, args: string[]) => {
    runs.push(args);
    events.push('run');
    return answers.shift() ?? { code: 0, stdout: applied([USER]), stderr: '' };
  });
  return { runs, events };
}

/** Captures what the user was shown: modal warnings (the overwrite offer) and errors. */
function capture(answer: string | undefined) {
  const shown = { warnings: [] as string[], errors: [] as string[] };
  stub(vscode.window, 'showWarningMessage', async (m: string) => (shown.warnings.push(m), answer));
  stub(vscode.window, 'showErrorMessage', async (m: string) => (shown.errors.push(m), undefined));
  return shown;
}

/** `frx.runBuildRunner` set to [mode]. */
function buildMode(mode: 'always' | 'ask' | 'never'): void {
  stub(vscode.workspace, 'getConfiguration', () => ({
    get: (key: string, d: unknown) => (key === 'runBuildRunner' ? mode : d),
  }));
}

/** An app whose watch is [watching], counting refreshes. */
function app(watching = false) {
  const a = {
    context: {} as any,
    watch: { running: watching } as any,
    doctor: null,
    refreshes: 0,
    refresh: () => {},
    graph: async () => null,
  };
  a.refresh = () => void a.refreshes++;
  return a;
}

const opts = (a = app(), args = ['add-model', 'user', '--root', '/p']) => ({
  app: a,
  inv,
  args,
  cwd: '/p',
  title: 'creating',
  overwritePrompt: '"user" already exists. Overwrite?',
});

test('a refusal that is not a collision is reported, never offered as an overwrite', async () => {
  buildMode('never');
  const { runs } = scriptRuns([
    { code: 70, stdout: '', stderr: '✗ No models package. Create it with `frx add-package models`.\n' },
  ]);
  const shown = capture('Overwrite');

  const res = await scaffold.runScaffold(opts());

  assert.strictEqual(res, null);
  assert.deepStrictEqual(shown.warnings, [], 'no "already exists" modal for a missing package');
  assert.strictEqual(runs.length, 1, 'and no --force retry');
  assert.match(shown.errors[0] ?? '', /add-package models/, 'the real reason is what is said');
});

test('a collision offers the overwrite and retries with --force', async () => {
  buildMode('never');
  const { runs } = scriptRuns([
    { code: 70, stdout: '', stderr: `✗ models/lib/user.dart already exists.\n${OVERWRITE_HINT}\n` },
    { code: 0, stdout: applied([{ ...USER, op: 'overwrite' }]), stderr: '' },
  ]);
  const shown = capture('Overwrite');
  const a = app();

  const res = await scaffold.runScaffold(opts(a));

  assert.ok(res);
  assert.strictEqual(shown.warnings.length, 1);
  assert.deepStrictEqual(runs[1], [...runs[0], '--force']);
  assert.strictEqual(a.refreshes, 1);
});

test('the substate guard says the same sentence, so it is a collision too', () => {
  assert.strictEqual(
    scaffold.isCollision({
      code: 70,
      stdout: '',
      stderr: `✗ business/lib/redux/profile already exists. ${OVERWRITE_HINT}\n`,
    }),
    true,
  );
  assert.strictEqual(scaffold.isCollision({ code: 1, stdout: '', stderr: OVERWRITE_HINT }), false);
});

test('a write runs with --json, and the file to open comes off its changeset', async () => {
  // Absolute, as the format states every path — not regexed out of the human
  // report and resolved against whatever directory the command ran in.
  buildMode('never');
  const { runs } = scriptRuns([]);
  const written = await scaffold.runScaffold(opts());
  assert.ok(runs[0].includes('--json'));
  assert.strictEqual(queries.writtenFile(written!.plan, '.dart'), '/p/models/lib/user.dart');
  assert.strictEqual(written!.build, 'none');
});

test('-b goes to a command that takes it, as the setting says', async () => {
  const cases: ['always' | 'never', string[]][] = [
    ['always', ['-b']],
    ['never', []],
  ];
  for (const [mode, flag] of cases) {
    buildMode(mode);
    assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-model'), flag, mode);
  }
});

test('-b never goes to a command that cannot take it, nor while the watch builds', async () => {
  buildMode('always');
  let asked = 0;
  stub(vscode.window, 'showInformationMessage', async () => void asked++);
  assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-action'), [], 'add-action has no -b');
  assert.deepStrictEqual(await scaffold.buildFlag(app(true), 'add-model'), [], 'the watch regenerates');
  buildMode('ask');
  assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-selector'), []);
  assert.strictEqual(asked, 0, 'nothing to ask about either');
});

test('in ask mode the question comes before the run, and its answer rides on it', async () => {
  // It used to come after — and `add-field` built without asking, and `rename`
  // took `ask` to mean never.
  buildMode('ask');
  const { runs, events } = scriptRuns([]);
  stub(vscode.window, 'showInformationMessage', async (_m: string, ...items: string[]) => {
    events.push('ask');
    return items[0];
  });
  await scaffold.runScaffold(opts(app(), ['add-field', 'profile', 'email:String?', '--root', '/p']));
  assert.deepStrictEqual(events.slice(0, 2), ['ask', 'run']);
  assert.ok(runs[0].includes('-b'));
});

test('a build that fails after the write is still a write — refreshed, and reported as failed', async () => {
  buildMode('always');
  scriptRuns([
    {
      code: 1,
      stdout: applied([USER], { package: '/p/models', command: 'dart run build_runner build', ran: true, handedToWatch: false }),
      stderr: '[SEVERE] freezed on lib/user.dart\n',
    },
  ]);
  const shown = capture(undefined);
  const a = app();

  const written = await scaffold.runScaffold(opts(a));

  assert.strictEqual(written?.build, 'failed');
  assert.strictEqual(a.refreshes, 1, 'the files are there');
  assert.deepStrictEqual(shown.errors, [], 'not reported as a command that did nothing');
  scaffold.sayDone('created user', written!);
  assert.match(shown.warnings[0] ?? '', /created user, but build_runner failed/);
});

test('a build left to a running watch says so', async () => {
  buildMode('always');
  scriptRuns([
    {
      code: 0,
      stdout: applied([USER], { package: '/p/models', command: 'x', ran: false, handedToWatch: true }),
      stderr: '',
    },
  ]);
  const written = await scaffold.runScaffold(opts());
  assert.strictEqual(written?.build, 'watch');
});
