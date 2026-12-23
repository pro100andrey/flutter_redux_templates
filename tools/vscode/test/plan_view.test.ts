import { contextKey, reset, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import { applyPending, askWithPlan, discardPending, registerPlan, showPending } from '../src/plan_view';
import type { PlanItem } from '../src/plan_view';
import type { WritePlan } from '../src/queries';

/// The plan surface: the files in a section of the FRX panel, what changes in
/// each in the editor's own view of several diffs, and the answer on that view's
/// tab. What has to hold is that the gate showing Apply and Discard tracks the
/// plan's own tabs exactly, and that every way out of the wait resolves it once.

const ROOT = fs.mkdtempSync(path.join(os.tmpdir(), 'frx-plan-'));
process.on('exit', () => fs.rmSync(ROOT, { recursive: true, force: true }));

const FILES: Record<string, string> = {
  'business/lib/redux/theme/models/theme_state.dart': 'class ThemeState {}\n',
  'business/lib/redux/theme/models/theme_state.freezed.dart': '// generated\n',
  'business/lib/redux/theme/actions/set_mode_action.dart': 'theme\n',
  'business/lib/redux/app_state.dart': 'ThemeState theme,\n',
};
for (const [file, text] of Object.entries(FILES)) {
  fs.mkdirSync(path.dirname(path.join(ROOT, file)), { recursive: true });
  fs.writeFileSync(path.join(ROOT, file), text);
}
const at = (file: string) => path.join(ROOT, file);

const plan: WritePlan = {
  command: 'rename',
  applied: false,
  changes: [
    { op: 'delete', path: at('business/lib/redux/theme/models/theme_state.freezed.dart') },
    { op: 'edit', path: at('business/lib/redux/app_state.dart'), diff: '@@ -1,1 +1,1 @@\n-ThemeState theme,\n+LookState look,\n' },
    { op: 'edit', path: at('business/lib/redux/theme/models/theme_state.dart'), diff: '@@ -1,1 +1,1 @@\n-class ThemeState {}\n+class LookState {}\n' },
    {
      op: 'move',
      from: at('business/lib/redux/theme/models/theme_state.dart'),
      path: at('business/lib/redux/look/models/look_state.dart'),
    },
    {
      op: 'move',
      from: at('business/lib/redux/theme/actions/set_mode_action.dart'),
      path: at('business/lib/redux/look/actions/set_mode_action.dart'),
    },
  ],
};

/** Wait until [ready], for the files a plan reads first. */
async function until(ready: () => unknown): Promise<void> {
  for (let i = 0; i < 400 && !ready(); i++) await new Promise((r) => setTimeout(r, 2));
  assert.ok(ready(), 'it never happened');
}

const opens = () => vscode._commands.filter((c) => c.id === 'vscode.changes');
/** The documents the diff view was last asked to show: `[label, before, after]` each. */
const lastDocs = (): any[][] => opens().at(-1)!.args[1];
const textOf = (uri: any): string => vscode._documents.get('frx-plan').provideTextDocumentContent(uri);
const view = () => vscode._views.get('frx.plan');
const rows = (item?: PlanItem): PlanItem[] => view().options.treeDataProvider.getChildren(item);
/** The tab VSCode makes for `vscode.changes`: an input of several diffs, of no published class. */
const planTab = (docs = lastDocs()): any => ({
  label: 'plan',
  input: { textDiffs: docs.map(([, original, modified]) => ({ original, modified })) },
});

/**
 * Plan → its tab → the wait, still outstanding.
 *
 * Wrapped in an object rather than returned bare: `await` flattens a promise of
 * a promise, so returning the wait directly would make every caller sit on an
 * answer nobody has given yet.
 */
async function pendingPlan(heading = {}): Promise<{ answer: Promise<boolean> }> {
  reset();
  registerPlan();
  const answer = askWithPlan(ROOT, plan, { title: 'Rename "theme" → "look"', ...heading }, 'Rename "theme" → "look"?');
  await until(() => opens().length);
  vscode.window.tabGroups._open(planTab());
  return { answer };
}

test('the plan opens as the editor’s own diffs: the text before and after, named from the root', async () => {
  await pendingPlan();
  assert.strictEqual(opens()[0].args[0], 'Rename "theme" → "look"');
  const docs = lastDocs();
  assert.deepStrictEqual(
    docs.map(([, before, after]) => [before?.path, after?.path]),
    [
      ['/business/lib/redux/theme/models/theme_state.dart', '/business/lib/redux/look/models/look_state.dart'],
      ['/business/lib/redux/theme/actions/set_mode_action.dart', '/business/lib/redux/look/actions/set_mode_action.dart'],
      ['/business/lib/redux/app_state.dart', '/business/lib/redux/app_state.dart'],
    ],
    'in the panel’s order, and without what build_runner writes',
  );
  assert.strictEqual(textOf(docs[0][1]), 'class ThemeState {}\n');
  assert.strictEqual(textOf(docs[0][2]), 'class LookState {}\n');
  assert.strictEqual(textOf(docs[1][2]), 'theme\n', 'moved as it is');
  // A reusable tab would be taken over by the next file opened, and closing it is a No.
  assert.ok(vscode._commands.some((c) => c.id === 'workbench.action.keepEditor'));
  discardPending();
});

test('the section lists every file, by its name first and all of it in the tooltip', async () => {
  await pendingPlan({ warnings: [' child pages are left behind ', ''] });
  assert.strictEqual(contextKey('frx.planPending'), true);
  assert.strictEqual(view().title, 'Plan: 4 files');
  // Whole, over the files: a row would be cut at the panel's width.
  assert.strictEqual(view().message, 'Nothing is written until you press Apply. ⚠ child pages are left behind');
  assert.deepStrictEqual(
    rows().map((g) => [g.label, g.description, rows(g).map((f) => `${f.label}|${f.description}`)]),
    [
      ['Moved', '2', ['look_state.dart|1 line · was theme_state.dart', 'set_mode_action.dart|from redux/theme/actions']],
      ['Edited in business', '1', ['app_state.dart|1 line · redux']],
      ['Deleted', '1', ['theme_state.freezed.dart|redux/theme/models']],
    ],
  );
  const [moved] = rows(rows()[0]);
  assert.match(String(moved.tooltip), /theme\/models\/theme_state\.dart\n→ .*look\/models\/look_state\.dart\n1 line changed/);
  assert.strictEqual(moved.command!.command, 'vscode.diff');
  assert.strictEqual(rows(rows()[2])[0].command!.command, 'vscode.open', 'a deleted file has nothing to compare with');
  assert.strictEqual(view().revealed.length, 1, 'and the panel is brought up');
  discardPending();
});

test('a warning wraps inside the names it holds: the panel cuts a line it cannot break', async () => {
  const warning = 'app/lib/connectors/log_in_page_connector.dart still names ForgotPasswordRoute, not OrganizationBillingRoute.';
  await pendingPlan({ warnings: [warning] });
  const said: string = view().message.split('⚠ ')[1];
  assert.strictEqual(said.replaceAll('\u200b', ''), warning);
  assert.ok(said.split(/[\s\u200b]/).every((piece) => piece.length <= 20), said);
  assert.ok(said.includes('ForgotPasswordRoute'), 'a name that fits is left whole');
  discardPending();
});

test('a long plan opens with its later groups shut', async () => {
  reset();
  registerPlan();
  const many: WritePlan = {
    ...plan,
    changes: ['app', 'business', 'ui'].flatMap((pkg) =>
      Array.from({ length: 10 }, (_, i) => ({ op: 'create' as const, path: at(`${pkg}/lib/f${i}.dart`) }))),
  };
  many.changes = many.changes.map((c) => ({ ...c, op: 'edit' as const }));
  void askWithPlan(ROOT, many, { title: 'x' }, 'x?');
  await until(() => opens().length);
  assert.deepStrictEqual(rows().map((g) => g.collapsibleState), [
    vscode.TreeItemCollapsibleState.Expanded,
    vscode.TreeItemCollapsibleState.Collapsed,
    vscode.TreeItemCollapsibleState.Collapsed,
  ]);
  discardPending();
});

test('a diff that no longer fits is shown as the CLI wrote it, never as no change', async () => {
  reset();
  registerPlan();
  const diff = '@@ -1,1 +1,1 @@\n-something else\n+x\n';
  void askWithPlan(ROOT, { ...plan, changes: [{ op: 'edit', path: at('business/lib/redux/app_state.dart'), diff }] }, { title: 'x' }, 'x?');
  await until(() => opens().length);
  assert.strictEqual(textOf(lastDocs()[0][2]), diff);
  discardPending();
});

test('generated files alone are shown: there is nothing else to look at', async () => {
  reset();
  registerPlan();
  void askWithPlan(ROOT, { ...plan, changes: plan.changes.slice(0, 1) }, { title: 'x' }, 'x?');
  await until(() => opens().length);
  assert.strictEqual(lastDocs().length, 1);
  assert.strictEqual(lastDocs()[0][2], undefined, 'nothing after');
  discardPending();
});

test('the toolbar gate is raised only while a tab of the plan is the active one', async () => {
  const { answer } = await pendingPlan();
  assert.strictEqual(contextKey('frx.planTabActive'), true);

  // Another file, and the buttons go — but the plan is still waiting.
  vscode.window.tabGroups._activate({ label: 'app_state.dart', input: {} });
  assert.strictEqual(contextKey('frx.planTabActive'), false);
  assert.strictEqual(vscode._statusBar.length, 1, 'the chip says the plan is still waiting');

  // One file of it, opened from the section, is the plan too.
  const [, before, after] = lastDocs()[0];
  vscode.window.tabGroups._activate({ label: 'one', input: new vscode.TabInputTextDiff(before, after) });
  assert.strictEqual(contextKey('frx.planTabActive'), true);

  // Somebody else's diffs are not.
  const other = vscode.Uri.from({ scheme: 'git', path: '/x', query: '0.after' });
  vscode.window.tabGroups._activate(planTab([[other, other, other]]));
  assert.strictEqual(contextKey('frx.planTabActive'), false);
  discardPending();
  await answer;
});

test('Apply resolves the wait, and Discard resolves it the other way', async () => {
  const yes = await pendingPlan();
  applyPending();
  assert.strictEqual(await yes.answer, true);

  const no = await pendingPlan();
  discardPending();
  assert.strictEqual(await no.answer, false);
});

test('answering retires the plan: tabs, documents, section, gate and chip', async () => {
  const { answer } = await pendingPlan();
  const [, before, after] = lastDocs()[0];
  vscode.window.tabGroups._open({ label: 'one', input: new vscode.TabInputTextDiff(before, after) });
  vscode.window.tabGroups._open({ label: 'mine', input: {} });
  assert.strictEqual(vscode._statusBar.length, 1);
  applyPending();
  await answer;
  await until(() => textOf(after) === '');

  assert.deepStrictEqual(vscode.window.tabGroups._group.tabs.map((t: any) => t.label), ['mine']);
  assert.strictEqual(contextKey('frx.planTabActive'), false);
  assert.strictEqual(contextKey('frx.planPending'), false);
  assert.deepStrictEqual(rows(), []);
  assert.strictEqual(vscode._statusBar.length, 0, 'the chip is gone');
});

test('closing the plan tab is a No; closing one file of it is not', async () => {
  const { answer } = await pendingPlan();
  const [, before, after] = lastDocs()[0];
  const one = { label: 'one', input: new vscode.TabInputTextDiff(before, after) };
  vscode.window.tabGroups._open(one);
  await vscode.window.tabGroups.close(one);
  assert.strictEqual(await settledAfterGrace(answer), false);

  await vscode.window.tabGroups.close(vscode.window.tabGroups._group.tabs[0]);
  assert.strictEqual(await answer, false);
  assert.strictEqual(vscode._statusBar.length, 0);
});

/** Whether [answer] has settled by the time a close's grace has passed. */
async function settledAfterGrace(answer: Promise<boolean>): Promise<boolean> {
  let settled = false;
  void answer.then(() => (settled = true));
  await new Promise((r) => setTimeout(r, 150));
  return settled;
}

test('dragging the plan tab to another group is not a No', async () => {
  // A move is reported as a close in one group and an open in the other, and
  // the close used to answer the plan — which vanished, with nothing applied.
  const { answer } = await pendingPlan();
  const tabs = vscode.window.tabGroups;
  const moved = tabs._group.tabs[0];
  tabs._open(planTab()); // the target group's, first
  await tabs.close(moved);
  assert.strictEqual(await settledAfterGrace(answer), false, 'opened first, then closed');
  assert.strictEqual(vscode._statusBar.length, 1, 'still waiting');

  await tabs.close(tabs._group.tabs[0]);
  tabs._open(planTab()); // the other order, a moment later
  assert.strictEqual(await settledAfterGrace(answer), false, 'closed, then opened');

  applyPending();
  assert.strictEqual(await answer, true);
});

test('a second plan has documents of its own, and retires the first', async () => {
  const { answer: first } = await pendingPlan();
  const firstDoc = lastDocs()[0][2];

  // The bug this pins: ask for a removal straight after a rename and the
  // *rename's* plan is what appears. VSCode caches a text model by URI and keeps
  // it past the editor that used it, so two plans never share one.
  const second = askWithPlan(ROOT, plan, { title: 'y' }, 'Remove "theme"? This deletes its files.');
  assert.strictEqual(await first, false, 'the superseded plan answers No');
  await until(() => opens().length === 2);
  assert.notStrictEqual(lastDocs()[0][2].toString(), firstDoc.toString());
  assert.strictEqual(vscode.window.tabGroups._group.tabs.length, 0, 'the first tab is gone');
  assert.strictEqual(contextKey('frx.planPending'), true, 'and the section is the second’s');

  vscode.window.tabGroups._open(planTab());
  assert.strictEqual(contextKey('frx.planTabActive'), true, 'the new plan’s buttons are live');
  applyPending();
  assert.strictEqual(await second, true);
});

test('a plan superseded while it is still being read never opens', async () => {
  reset();
  registerPlan();
  const first = askWithPlan(ROOT, plan, { title: 'x' }, 'Remove "a"?');
  const second = askWithPlan(ROOT, plan, { title: 'y' }, 'Remove "b"?');
  assert.strictEqual(await first, false);
  await until(() => opens().length);
  await new Promise((r) => setTimeout(r, 20));
  assert.deepStrictEqual(opens().map((o) => o.args[0]), ['y'], 'only the plan still waiting is opened');
  assert.strictEqual(vscode._statusBar.length, 1, 'one chip, the second plan\'s');
  discardPending();
  assert.strictEqual(await second, false);
});

test('a plan’s tab left from the window before is closed: its documents went with it', () => {
  reset();
  const doc = vscode.Uri.from({ scheme: 'frx-plan', path: '/a.dart', query: '0.after' });
  vscode.window.tabGroups._open(planTab([[doc, doc, doc]]));
  vscode.window.tabGroups._open({ label: 'mine', input: {} });
  registerPlan();
  assert.deepStrictEqual(vscode.window.tabGroups._group.tabs.map((t: any) => t.label), ['mine']);
});

test('the chip carries the question without its mark, and brings the plan back', async () => {
  reset();
  registerPlan();
  void askWithPlan(ROOT, plan, { title: 'x' }, 'Remove "theme"? This deletes its files and unwires it.');
  assert.strictEqual(vscode._statusBar[0].text, '$(edit) FRX: Remove "theme"');
  // Applying is only ever reachable past the plan — the chip shows it.
  assert.strictEqual(vscode._statusBar[0].command, 'frx.planShow');
  await until(() => opens().length);
  await showPending();
  assert.strictEqual(opens().length, 2);
  discardPending();
  await showPending();
  assert.strictEqual(opens().length, 2, 'an answered plan is not shown again');
});
