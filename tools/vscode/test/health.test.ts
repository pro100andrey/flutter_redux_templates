// The panel's Health section: what it says for each state of the audit and the watch.
import { fakeContext, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import { chooseCodegen, codegenMode } from '../src/codegen_choice';
import { FrxHealth } from '../src/health';
import type { DoctorFinding } from '../src/queries';

const finding = (fix: DoctorFinding['fix'], severity: DoctorFinding['severity'] = 'warn'): DoctorFinding => ({
  severity,
  message: `about ${fix}`,
  file: '/p/a.dart',
  fix,
});

function health(audit: any, watch = { running: false, enabled: false }, mode: any = 'ask') {
  const never = () => ({ dispose() {} });
  return new FrxHealth({ audit, onDidChange: never } as any, { ...watch, onDidChange: never } as any, () => mode);
}
const said = (h: FrxHealth) => h.getChildren().map((r) => [r.label, r.description]);

test('a clean project says so, and puts no number on the icon', () => {
  const h = health({ findings: [] });
  assert.deepStrictEqual(said(h), [
    ['Wiring', 'ok'],
    ['Codegen', 'ok'],
    ['Watch', 'off'],
    ['build_runner', 'asks'],
  ]);
  assert.strictEqual(h.badge, undefined);
});

test('a row says one word, and all of it in the tooltip', () => {
  const rows = health({ findings: [] }, { running: true, enabled: true }).getChildren();
  assert.ok(rows.every((r) => `${r.label} ${r.description}`.length <= 21), 'a narrow panel cuts the rest');
  assert.match(String(rows[2].tooltip), /^Generating code on save: /);
});

test('findings stand under what they are about, and are counted on the icon', () => {
  const h = health({ findings: [finding('build_runner'), finding(null, 'error'), finding('orphan')] });
  const [wiring, code] = h.getChildren();
  assert.deepStrictEqual([wiring.description, code.description], ['2 problems', '1 problem']);
  assert.deepStrictEqual([(wiring.iconPath as any).id, (code.iconPath as any).id], ['error', 'warning']);
  assert.deepStrictEqual(h.getChildren(wiring).map((r) => r.label), ['about null', 'about orphan']);
  assert.strictEqual(h.getChildren(wiring)[0].command?.command, 'vscode.open');
  assert.strictEqual(wiring.contextValue, 'frxFixable', 'the wand is where something can be fixed');
  assert.strictEqual(h.badge?.value, 3);
});

test('a finding leads with its file and what is wrong, not with the path to it', () => {
  const said = 'business/lib/redux/cart/models/cart_state.dart — freezed part missing (run build_runner).';
  const file = '/p/business/lib/redux/cart/models/cart_state.dart';
  const h = health({ findings: [{ severity: 'error', message: said, file, fix: 'build_runner' }] });
  const [row] = h.getChildren(h.getChildren()[1]);
  assert.deepStrictEqual(
    [row.label, row.description, row.tooltip],
    ['cart_state.dart', 'freezed part missing (run build_runner).', said],
  );
});

test('no audit is not a clean one', () => {
  const h = health({ pending: 'the last audit could not run' });
  assert.deepStrictEqual(said(h)[0], ['Wiring', 'the last audit could not run']);
  assert.strictEqual(h.badge, undefined);
});

test('the watch offers the button that changes it, and answers for generated code while it runs', () => {
  const on = health({ findings: [] }, { running: true, enabled: true }, 'never').getChildren();
  assert.strictEqual(on[2].contextValue, 'frxWatchOn');
  assert.strictEqual(on[3].description, 'by watch');
  const died = health({ findings: [] }, { running: false, enabled: true }).getChildren();
  assert.deepStrictEqual([died[2].description, died[2].contextValue], ['stopped', 'frxWatchOff']);
});

test('the answer about generated code is changed here, and the setting still overrules it', async () => {
  const context = fakeContext();
  let mode = 'ask';
  stub(vscode.workspace, 'getConfiguration', () => ({ get: () => mode }));
  vscode._quickPick = (rows: any[]) => rows.find((r) => r.mode === 'never');
  await chooseCodegen(context, '/p');
  assert.deepStrictEqual([codegenMode(context, '/p'), codegenMode(context, '/q')], ['never', 'ask']);
  vscode._quickPick = (rows: any[]) => rows.find((r) => r.mode === 'ask');
  await chooseCodegen(context, '/p');
  assert.strictEqual(codegenMode(context, '/p'), 'ask', 'it can be forgotten again');

  mode = 'always';
  vscode._commands = [];
  await chooseCodegen(context, '/p');
  assert.strictEqual(vscode._commands[0].id, 'workbench.action.openSettings', 'an answer here would change nothing');
});
