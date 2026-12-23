// The scaffold engine: the one build decision, the overwrite offer, and what a
// write reports.
//
// Exit 70 is every refusal the CLI makes, so the offer to overwrite has to be
// keyed on the collision guard's own sentence — anything else sent a refusal
// like "Create it with `frx add-package models`" round the "already exists.
// Overwrite?" modal and back through `--force`.
import { fakeContext, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import queries = require('../src/queries');
import scaffold = require('../src/scaffold');
import { OVERWRITE_HINT } from '../src/generated/contract';
import type { RunResult } from '../src/frx';

const inv = { cmd: 'frx', baseArgs: [], label: 'frx', source: 'installed' as const, version: '0.0.0' };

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

/** `frx.runBuildRunner` set to [mode] — as typed into settings.json, so not always one of the three. */
function buildMode(mode: string): void {
  stub(vscode.workspace, 'getConfiguration', () => ({
    get: (key: string, d: unknown) => (key === 'runBuildRunner' ? mode : d),
  }));
}

/** An app whose watch is [watching] — over `/p`, the project `opts` writes to — counting refreshes. */
function app(watching = false, watchRoot = '/p') {
  const a = {
    context: fakeContext(),
    watch: { running: watching, root: watchRoot } as any,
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

test('a command that builds is always told whether to, as the setting says', async () => {
  // Not building used to be the flag's absence, which a `.frxrc` defaulting
  // the build on overruled: `never` built anyway.
  const cases: ['always' | 'never', string[]][] = [
    ['always', ['-b']],
    ['never', ['--no-build-runner']],
  ];
  for (const [mode, flag] of cases) {
    buildMode(mode);
    assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-model', '/p'), flag, mode);
  }
});

test('no build flag for a command that cannot take one; no build while the watch builds', async () => {
  buildMode('always');
  let asked = 0;
  stub(vscode.window, 'showInformationMessage', async () => void asked++);
  assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-action', '/p'), [], 'add-action has no -b');
  assert.deepStrictEqual(
    await scaffold.buildFlag(app(true), 'add-model', '/p'),
    ['--no-build-runner'],
    'the watch regenerates',
  );
  buildMode('ask');
  assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-selector', '/p'), []);
  assert.strictEqual(asked, 0, 'nothing to ask about either');
});

test('the watch that counts is the one over the project written to', async () => {
  // A's watch running said nothing about B's generated code, which was never
  // built — and the write into B was reported as left to the watch.
  buildMode('always');
  assert.deepStrictEqual(await scaffold.buildFlag(app(true, '/a'), 'add-model', '/p'), ['-b']);

  buildMode('never');
  scriptRuns([]);
  const written = await scaffold.runScaffold(opts(app(true, '/a')));
  assert.strictEqual(written?.build, 'none', 'not "watch will regenerate"');
});

test('a setting that is not one of the three is the default, not a crash', async () => {
  // `"Always"` matched no case and the spread of undefined threw "is not
  // iterable" from every command that builds.
  buildMode('Always');
  let asked = 0;
  stub(vscode.window, 'showInformationMessage', async () => (asked++, 'Never'));
  assert.deepStrictEqual(await scaffold.buildFlag(app(), 'add-model', '/p'), ['--no-build-runner']);
  assert.strictEqual(asked, 1, 'asked, as the default says');
});

test('in ask mode the question comes before the run, and its answer rides on it', async () => {
  // It used to come after — and `add-field` built without asking, and `rename`
  // took `ask` to mean never.
  buildMode('ask');
  const { runs, events } = scriptRuns([]);
  let options: any;
  stub(vscode.window, 'showInformationMessage', async (_m: string, opts: any, ...items: string[]) => {
    events.push('ask');
    options = opts;
    return items[0];
  });
  await scaffold.runScaffold(opts(app(), ['add-field', 'profile', 'email:String?', '--root', '/p']));
  assert.deepStrictEqual(events.slice(0, 2), ['ask', 'run']);
  assert.ok(runs[0].includes('-b'));
  // A notification can be hidden, and the command waited on it doing nothing.
  assert.strictEqual(options?.modal, true, 'the question cannot go unseen');
});

test('cancelling the build question cancels the command', async () => {
  buildMode('ask');
  const { runs } = scriptRuns([]);
  stub(vscode.window, 'showInformationMessage', async () => undefined);
  const written = await scaffold.runScaffold(opts());
  assert.strictEqual(written, null);
  assert.deepStrictEqual(runs, []);
});

test('a project is asked once: Always and Never are kept, for it and not for another', async () => {
  // A modal over the editor at every scaffold, field, rename and removal.
  buildMode('ask');
  for (const [answer, flag] of [['Always', '-b'], ['Never', '--no-build-runner']]) {
    let asked = 0;
    stub(vscode.window, 'showInformationMessage', async () => (asked++, answer));
    const a = app();
    assert.deepStrictEqual(await scaffold.buildFlag(a, 'add-model', '/p'), [flag], 'said to the CLI either way');
    assert.deepStrictEqual(await scaffold.buildFlag(a, 'rename', '/p'), [flag]);
    assert.strictEqual(asked, 1, `${answer} is remembered`);
    await scaffold.buildFlag(a, 'add-model', '/other');
    assert.strictEqual(asked, 2, 'another project has not answered');
  }
});

test('Just This Once builds and asks again; the setting overrules a kept answer', async () => {
  buildMode('ask');
  let asked = 0;
  stub(vscode.window, 'showInformationMessage', async () => (asked++, 'Just This Once'));
  const a = app();
  assert.deepStrictEqual(await scaffold.buildFlag(a, 'add-model', '/p'), ['-b']);
  await scaffold.buildFlag(a, 'add-model', '/p');
  assert.strictEqual(asked, 2);

  stub(vscode.window, 'showInformationMessage', async () => 'Never');
  await scaffold.buildFlag(a, 'add-model', '/p');
  buildMode('always');
  assert.deepStrictEqual(await scaffold.buildFlag(a, 'add-model', '/p'), ['-b']);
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

test('a build that could not start after the write is a failed build, not a failed command', async () => {
  // `dart` missing from PATH: the changeset was applied, the report printed,
  // and the exit non-zero — with the build given as not having run.
  buildMode('always');
  for (const build of [{ package: '/p/models', command: 'x', ran: false, handedToWatch: false }, undefined]) {
    scriptRuns([{ code: 70, stdout: applied([USER], build), stderr: '✗ could not start dart\n' }]);
    const shown = capture(undefined);
    const a = app();
    const written = await scaffold.runScaffold(opts(a));
    assert.strictEqual(written?.build, 'failed');
    assert.strictEqual(a.refreshes, 1, 'the files are there');
    assert.deepStrictEqual(shown.errors, [], 'not "FRX failed"');
  }
});

test('a command with no build step never says the watch will regenerate', async () => {
  buildMode('always');
  scriptRuns([{ code: 0, stdout: applied([{ ...USER, path: '/p/business/lib/redux/p/actions/foo_action.dart' }]), stderr: '' }]);
  const written = await scaffold.runScaffold(opts(app(true), ['add-action', 'foo', '--state', 'p', '--root', '/p']));
  assert.strictEqual(written?.build, 'none');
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

/** The FRX channel, keeping what is written to it. */
function channel(): string[] {
  const lines: string[] = [];
  stub(frx, 'output', () => ({ appendLine: (l: string) => lines.push(l), append() {}, show() {} }));
  return lines;
}

test('what the CLI warned about reaches the channel and a notification', async () => {
  // In machine mode its narration is not printed: "already present — skipped"
  // was read out of nothing, and the toast said "added field".
  buildMode('never');
  const lines = channel();
  const report = JSON.parse(applied([]));
  scriptRuns([{ code: 0, stdout: JSON.stringify({ ...report, warnings: ['email already present — skipped'] }), stderr: '' }]);
  const shown = capture(undefined);

  await scaffold.runScaffold(opts(app(), ['add-field', 'profile', 'email:String?', '--root', '/p']));

  assert.ok(lines.some((l) => l.includes('email already present — skipped')));
  assert.deepStrictEqual(shown.warnings, ['FRX: email already present — skipped']);

  const more = { ...report, warnings: ['one', 'two'] };
  scriptRuns([{ code: 0, stdout: JSON.stringify(more), stderr: '' }]);
  await scaffold.runScaffold(opts());
  assert.match(shown.warnings[1] ?? '', /2 warnings — see the FRX output/);
});

test('a report without warnings warns about nothing', async () => {
  buildMode('never');
  scriptRuns([]);
  const shown = capture(undefined);
  await scaffold.runScaffold(opts());
  assert.deepStrictEqual(shown.warnings, []);
});
