// The audit's own commands — "Doctor" and "Doctor — fix" — and which project
// they act on.
import { FAKE_INV, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import resolve = require('../src/resolve');
import paths = require('../src/paths');
import { FrxDoctor } from '../src/doctor';
import type { RunResult } from '../src/frx';

/** Scripts `frx doctor`'s exits in order; records the argument lists. */
function script(answers: Partial<RunResult>[] = []): string[][] {
  const runs: string[][] = [];
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(frx, 'runWithProgress', async (_t: string, _i: unknown, args: string[]) => {
    runs.push(args);
    return { code: 0, stdout: '', stderr: '', ...answers.shift() };
  });
  return runs;
}

test('the audit repairs and re-audits its own project, not whichever one is being edited', async () => {
  // What a command acts on follows the active editor, and falls back to the
  // window's project. The audit's findings are its session's, so its commands
  // are too: with two projects open, "fix" repaired one and re-audited the other.
  stub(paths, 'findWorkspaceRoot', () => '/other');
  const runs = script();
  let changed = 0;
  const doctor = new FrxDoctor({} as any, '/mine', () => changed++);

  await doctor.fix();
  await doctor.run();

  assert.deepStrictEqual(runs, [
    ['doctor', '--fix', '--root', '/mine'],
    ['doctor', '--root', '/mine'],
  ]);
  assert.strictEqual(changed, 2, 'each re-mirrors the findings');
});

test('"errors found" is a verdict; a run that could not audit is a failure', async () => {
  const errors: string[] = [];
  stub(vscode.window, 'showErrorMessage', async (m: string) => void errors.push(m));
  script([{ code: 1 }, { code: 70, stderr: '✗ Not inside a frx project.' }, { code: -1, stderr: 'cancelled' }]);
  const doctor = new FrxDoctor({} as any, '/mine', () => {});

  await doctor.run();
  assert.deepStrictEqual(errors, [], 'exit 1 is the audit saying what it found');
  await doctor.run();
  await doctor.run();
  assert.strictEqual(errors.length, 2);
  assert.match(errors[0], /exit 70/);
});
