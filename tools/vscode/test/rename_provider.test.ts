// F2 on an artifact: one `frx which` per rename, not one per step of it.
import { stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import cursor = require('../src/cursor');
import { FrxRenameProvider } from '../src/rename_provider';

/** A document at [version] whose word under the cursor is `LogInState`. */
function doc(version: number): any {
  return { uri: vscode.Uri.file('/repo/log_in_state.dart'), version, getText: () => 'LogInState' };
}

const at = (line: number, character: number) => new vscode.Position(line, character);

function countWhich(): () => number {
  let asked = 0;
  stub(cursor, 'artifactAt', async () => {
    asked++;
    return {
      range: new vscode.Range(at(0, 0), at(0, 10)),
      match: { kind: 'substate', name: 'logIn', suffix: 'State', prefix: null },
    };
  });
  return () => asked;
}

test('prepareRename and provideRenameEdits for one F2 ask frx once', async () => {
  const asked = countWhich();
  const provider = new FrxRenameProvider({} as any);

  await provider.prepareRename(doc(1), at(3, 7));
  await provider.provideRenameEdits(doc(1), at(3, 7), 'SessionState');

  assert.strictEqual(asked(), 1);
  const renamed = vscode._commands.find((c) => c.id === 'frx.rename');
  assert.deepStrictEqual(renamed?.args[0], { name: 'logIn', newName: 'Session', kind: 'substate' });
});

test('an edit in between, or another position, is asked about afresh', async () => {
  const asked = countWhich();
  const provider = new FrxRenameProvider({} as any);

  await provider.prepareRename(doc(1), at(3, 7));
  await provider.prepareRename(doc(2), at(3, 7));
  await provider.prepareRename(doc(2), at(4, 0));

  assert.strictEqual(asked(), 3);
});

test('a failed answer is not kept: the next F2 at the same spot asks again', async () => {
  // `which` failing once — a CLI mid-reinstall — was cached as "not ours" for
  // that spot, and every F2 there fell through to the Dart rename.
  const answers = [null, { range: new vscode.Range(at(0, 0), at(0, 10)), match: { kind: 'substate', name: 'logIn', suffix: 'State', prefix: null } }];
  let asked = 0;
  stub(cursor, 'artifactAt', async () => answers[asked++]);
  const provider = new FrxRenameProvider({} as any);

  await assert.rejects(provider.prepareRename(doc(1), at(3, 7)), /Not an FRX/);
  const prepared = await provider.prepareRename(doc(1), at(3, 7));
  assert.strictEqual(prepared.placeholder, 'LogInState');
  assert.strictEqual(asked, 2);
});

test('a found answer serves its own F2 only', async () => {
  const asked = countWhich();
  const provider = new FrxRenameProvider({} as any);
  await provider.prepareRename(doc(1), at(3, 7));
  await provider.provideRenameEdits(doc(1), at(3, 7), 'SessionState');
  await provider.prepareRename(doc(1), at(3, 7));
  assert.strictEqual(asked(), 2, 'a second F2 is a second question');
});
