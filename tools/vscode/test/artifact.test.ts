// Rename and removal: one preview → plan → confirm → apply pipeline.
//
// The two commands each kept a copy of it, differing in their titles and in the
// removal's usage-error branch — and, less visibly, in their build policy:
// `rename` built only on `always`, so `ask` meant never.
import { FAKE_INV, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import artifact = require('../src/commands/artifact');
import create = require('../src/commands/create');
import frx = require('../src/frx');
import plan = require('../src/plan_view');
import project = require('../src/project');
import type { RunResult } from '../src/frx';

const PLAN = JSON.stringify({
  command: 'rename',
  applied: false,
  changes: [{ op: 'edit', path: '/p/business/lib/redux/app_state.dart' }],
});
const APPLIED = PLAN.replace('"applied":false', '"applied":true');

/** Scripts the CLI's answers in order; records every argument list and the question. */
function script(answers: RunResult[], go = true) {
  const runs: string[][] = [];
  const asked: string[] = [];
  stub(project, 'resolveTarget', async () => ({ inv: FAKE_INV, targetDir: '/p' }));
  stub(frx, 'runWithProgress', async (_t: string, _i: unknown, args: string[]) => {
    runs.push(args);
    return answers.shift() ?? { code: 0, stdout: APPLIED, stderr: '' };
  });
  stub(plan, 'askWithPlan', async (_c: unknown, _p: unknown, _h: unknown, question: string) => {
    asked.push(question);
    return go;
  });
  return { runs, asked };
}

function app() {
  const a = { context: {} as any, watch: null, doctor: null, refreshes: 0, refresh: () => {}, graph: async () => null };
  a.refresh = () => void a.refreshes++;
  return a;
}

function buildMode(mode: 'always' | 'ask' | 'never', answer?: string): void {
  stub(vscode.workspace, 'getConfiguration', () => ({
    get: (key: string, d: unknown) => (key === 'runBuildRunner' ? mode : d),
  }));
  stub(vscode.window, 'showInformationMessage', async (_m: string, ...items: string[]) =>
    items.length ? answer : undefined,
  );
}

test('a rename previews, asks over its plan, then applies — building in ask mode when told to', async () => {
  buildMode('ask', 'Run build_runner');
  const { runs, asked } = script([{ code: 0, stdout: PLAN, stderr: '' }]);
  const a = app();

  await artifact.renameArtifact(a, { name: 'theme', newName: 'appTheme', kind: 'substate' });

  assert.deepStrictEqual(runs[0], ['rename', 'theme', 'appTheme', '--root', '/p', '--kind', 'substate', '--json']);
  assert.deepStrictEqual(asked, ['Rename "theme" → "appTheme"?']);
  assert.deepStrictEqual(runs[1].slice(-3), ['--apply', '--json', '-b'], '`ask` is a question, not a no');
  assert.strictEqual(a.refreshes, 1);
});

test('a plan answered No applies nothing', async () => {
  buildMode('never');
  const { runs } = script([{ code: 0, stdout: PLAN, stderr: '' }], false);
  await artifact.removeArtifact(app(), { frxName: 'profile', frxKind: 'substate' });
  assert.strictEqual(runs.length, 1, 'the preview only');
});

test('an ambiguous removal asks which kind, and starts again with it', async () => {
  buildMode('never');
  const { runs } = script([
    {
      code: 64,
      stdout: '',
      stderr: '"Profile" matches both a substate (profile) and a page (ProfileRoute). Disambiguate with --kind substate|page.',
    },
    { code: 0, stdout: PLAN, stderr: '' },
  ]);
  stub(vscode.window, 'showQuickPick', async (items: any[]) => items.find((i) => i.label === 'page'));

  await artifact.removeArtifact(app(), { frxName: 'Profile' });

  assert.deepStrictEqual(runs[1], ['remove', 'Profile', '--root', '/p', '--kind', 'page', '--json']);
  assert.deepStrictEqual(runs[2], ['remove', 'Profile', '--root', '/p', '--kind', 'page', '--apply', '--json', '--no-build-runner']);
});

test('a build that fails after the apply is reported with it, and the tree still refreshes', async () => {
  buildMode('always');
  const { runs } = script([
    { code: 0, stdout: PLAN, stderr: '' },
    { code: 1, stdout: APPLIED, stderr: '[SEVERE] freezed failed\n' },
  ]);
  const warnings: string[] = [];
  const errors: string[] = [];
  stub(vscode.window, 'showWarningMessage', async (m: string) => void warnings.push(m));
  stub(vscode.window, 'showErrorMessage', async (m: string) => void errors.push(m));
  const a = app();

  await artifact.removeArtifact(a, { frxName: 'profile', frxKind: 'substate' });

  assert.ok(runs[1].includes('-b'));
  assert.deepStrictEqual(errors, [], 'the removal happened; it is not a failed command');
  assert.match(warnings[0] ?? '', /removed "profile" — build_runner failed/);
  assert.strictEqual(a.refreshes, 1);
});

test('a refused rename says why, not the usage footer after the reason', async () => {
  buildMode('never');
  script([
    {
      code: 64,
      stdout: '',
      stderr:
        '"registration" is both a substate and a page. Disambiguate with --kind substate|page.\n\n' +
        'Usage: frx rename <old> <new> [arguments]\n-h, --help    Print this usage information.\n\n' +
        'Run "frx help" to see global options.\n',
    },
  ]);
  const warnings: string[] = [];
  stub(vscode.window, 'showWarningMessage', async (m: string) => void warnings.push(m));
  await artifact.renameArtifact(app(), { name: 'registration', newName: 'signUp' });
  assert.deepStrictEqual(warnings, [
    'FRX: "registration" is both a substate and a page. Disambiguate with --kind substate|page.',
  ]);
});

test("a tree row's inline actions act on the row's project, not the active editor's", async () => {
  // With the session on A and a file of B in the editor, Remove on A's `home`
  // ran `remove home --root B`.
  const roots: unknown[] = [];
  stub(project, 'resolveTarget', async (_c: unknown, root?: string) => (roots.push(root), null));
  await artifact.removeArtifact(app(), { frxName: 'home', frxKind: 'page', frxRoot: '/a' });
  await artifact.renameArtifact(app(), { frxName: 'home', frxKind: 'page', frxRoot: '/a' });
  await create.addAction(app(), 'profile', '/a');
  await create.addField(app(), 'profile', '/a');
  await create.addSelector(app(), 'profile', '/a');
  assert.deepStrictEqual(roots, ['/a', '/a', '/a', '/a', '/a']);

  await artifact.removeArtifact(app());
  assert.strictEqual(roots[5], undefined, 'the palette leaves it to the usual resolution');
});

test('the plan carries the warnings the report does — or stderr, from an older CLI', async () => {
  buildMode('never');
  const headings: any[] = [];
  const warned = JSON.stringify({ ...JSON.parse(PLAN), warnings: ['six files still import theme'] });
  const { runs } = script([{ code: 0, stdout: warned, stderr: 'ignored narration\n' }], false);
  stub(plan, 'askWithPlan', async (_c: unknown, _p: unknown, h: unknown) => (headings.push(h), false));
  await artifact.removeArtifact(app(), { frxName: 'theme', frxKind: 'substate' });
  assert.deepStrictEqual(headings[0].warnings, ['six files still import theme']);

  script([{ code: 0, stdout: PLAN, stderr: '⚠ child pages are left behind\n' }], false);
  stub(plan, 'askWithPlan', async (_c: unknown, _p: unknown, h: unknown) => (headings.push(h), false));
  await artifact.removeArtifact(app(), { frxName: 'tabs', frxKind: 'page' });
  assert.ok(headings[1].warnings.includes('⚠ child pages are left behind'));
  assert.strictEqual(runs.length, 1);
});

test('the apply runs quiet, and its warnings are counted in the closing message', async () => {
  // Not quiet, the applied changeset — kilobytes of JSON on one line — was
  // dumped into the FRX channel.
  buildMode('never');
  const quiet: (boolean | undefined)[] = [];
  const appliedWithWarnings = JSON.stringify({ ...JSON.parse(APPLIED), warnings: ['a', 'b'] });
  const answers = [
    { code: 0, stdout: PLAN, stderr: '' },
    { code: 0, stdout: appliedWithWarnings, stderr: '' },
  ];
  stub(project, 'resolveTarget', async () => ({ inv: FAKE_INV, targetDir: '/p' }));
  stub(frx, 'runWithProgress', async (_t: string, _i: unknown, _a: string[], _c: string, o?: any) => {
    quiet.push(o?.quiet);
    return answers.shift()!;
  });
  stub(plan, 'askWithPlan', async () => true);
  const warnings: string[] = [];
  stub(vscode.window, 'showWarningMessage', async (m: string) => void warnings.push(m));

  await artifact.removeArtifact(app(), { frxName: 'profile', frxKind: 'substate' });

  assert.deepStrictEqual(quiet, [true, true]);
  assert.match(warnings[0] ?? '', /removed "profile" — 2 warnings — see the FRX output/);
});
