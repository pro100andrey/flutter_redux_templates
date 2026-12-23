// Creating in one window: what it asks, what it no longer asks, and what it
// hands the CLI.
import { FAKE_INV, fakeContext, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import project = require('../src/project');
import queries = require('../src/queries');
import scaffold = require('../src/scaffold');
import create = require('../src/commands/create');

const slice = (name: string, folder: string) => ({
  id: `substate:${name}`,
  kind: 'substate',
  name,
  type: 'State',
  file: `/p/business/lib/redux/${folder}/models/${folder}_state.dart`,
});
const GRAPH = { nodes: [slice('logIn', 'log_in'), slice('theme', 'theme')], edges: [], unresolved: [], orphans: [] };

function setup(kept: Record<string, unknown> = {}) {
  const created: string[][] = [];
  const roots: unknown[] = [];
  stub(project, 'resolveTarget', async (_c: unknown, root?: string) => (roots.push(root), { inv: FAKE_INV, targetDir: '/p' }));
  stub(scaffold, 'create', async (o: { args: string[] }) => void created.push(o.args));
  stub(vscode.window, 'activeTextEditor', undefined);
  vscode._lastQuickPick = null;
  const app: any = { context: fakeContext(kept), watch: null, doctor: null, refresh() {}, graph: async () => GRAPH };
  return { app, created, roots };
}

/** Answers each window in turn: the name to type, and the row to choose by the start of its label. */
function answer(...steps: [name: string | null, row: string][]): { titles: string[]; rows: string[][] } {
  const seen = { titles: [] as string[], rows: [] as string[][] };
  vscode._driveQuickPick = (qp: any) => {
    const [name, row] = steps.shift()!;
    seen.titles.push(qp.title);
    seen.rows.push(qp.items.map((r: any) => r.label));
    if (name !== null) qp.value = name;
    qp.selectedItems = [qp.items.find((r: any) => r.label.includes(row))];
    qp.accept();
  };
  return seen;
}

test('an action is one window: its name, and Enter', async () => {
  const { app, created, roots } = setup();
  const seen = answer(['fetchProfile', 'sync']);
  await create.addAction(app, 'logIn', '/p');
  assert.deepStrictEqual(created, [['add-action', 'fetchProfile', '--state', 'logIn', '--kind', 'sync']]);
  assert.deepStrictEqual(seen.titles, ['FRX — Add Action to logIn'], 'the slice is said, not asked');
  assert.deepStrictEqual(roots, ['/p']);
});

test('the kind made last time comes first the next time', async () => {
  const kept = {};
  const first = setup(kept);
  answer(['a', 'async']);
  await create.addAction(first.app, 'logIn');
  const second = setup(kept);
  const seen = answer(['b', 'async']);
  await create.addAction(second.app, 'logIn');
  assert.strictEqual(seen.rows[0][0], 'async');
});

test('the slice is the one whose file is open, and picked only when there is none', async () => {
  const open = setup();
  stub(vscode.window, 'activeTextEditor', {
    document: { uri: vscode.Uri.file('/p/business/lib/redux/log_in/actions/log_in_action.dart') },
  });
  answer(['fetch', 'sync']);
  await create.addAction(open.app);
  assert.strictEqual(open.created[0][3], 'logIn', 'by its folder, which spells it differently');
  assert.strictEqual(vscode._lastQuickPick, null, 'nothing else was asked');

  const none = setup();
  vscode._quickPick = (items: any[]) => items.find((i) => i.label === 'theme');
  answer(['fetch', 'sync']);
  await create.addAction(none.app);
  assert.strictEqual(none.created[0][3], 'theme');
});

test('another slice and mixins are asked for, not asked: the window comes back with the name', async () => {
  const { app, created } = setup();
  stub(queries, 'listMixins', async () => [
    { name: 'retry', clause: 'Retry', summary: '', implies: null, conflictsWith: [] },
  ]);
  vscode._quickPick = (items: any[]) => items.find((i) => i.label === 'theme');
  const seen = answer(['fetch', 'Another substate'], [null, 'With mixins'], [null, 'retry'], [null, 'waiting']);
  await create.addAction(app, 'logIn');
  assert.deepStrictEqual(created, [
    ['add-action', 'fetch', '--state', 'theme', '--kind', 'waiting', '--mixin', 'retry'],
  ]);
  assert.strictEqual(seen.titles[3], 'FRX — Add Action to theme with retry');
});

test('cancelling creates nothing', async () => {
  const { app, created } = setup();
  vscode._driveQuickPick = (qp: any) => qp.hide();
  await create.addAction(app, 'logIn');
  await create.addSubstate(app);
  await create.addPage(app);
  assert.deepStrictEqual(created, []);
});

test('a substate and a page are one window each', async () => {
  const { app, created } = setup();
  answer(['profile', 'table'], ['home', 'Protected'], ['about', 'Public']);
  await create.addSubstate(app);
  await create.addPage(app);
  await create.addPage(app);
  assert.deepStrictEqual(created, [
    ['add-substate', 'profile', '--kind', 'table'],
    ['add-page', 'home'],
    ['add-page', 'about', '--public'],
  ]);
});
