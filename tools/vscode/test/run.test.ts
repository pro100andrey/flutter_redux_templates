// `frx.run` against real children: one that answers, and one that never does.
//
// A refresh asked for while one runs waits for it, so a single `frx graph` that
// hung — a wedged `dart run`, a stuck filesystem — held every later refresh of
// the tree and the audit for the rest of the session. A run can now be stopped,
// by a deadline or by its owner, and either way it settles.
import './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');

/** A child that never exits on its own. */
const hangs = {
  cmd: process.execPath,
  baseArgs: ['-e', 'setInterval(() => {}, 1000)'],
  label: 'node',
  source: 'configured' as const,
};

test('a run that outlives its timeout is stopped, and says why', async () => {
  const started = Date.now();
  const res = await frx.run(hangs, [], process.cwd(), { timeoutMs: 200 });
  assert.strictEqual(res.code, -1);
  assert.match(res.stderr, /no answer after/);
  assert.ok(Date.now() - started < 5000, 'settled at the deadline, not whenever the child exits');
});

test('an abort stops a run in flight', async () => {
  const owner = new AbortController();
  const running = frx.run(hangs, [], process.cwd(), { signal: owner.signal });
  setTimeout(() => owner.abort(), 50);
  const res = await running;
  assert.strictEqual(res.code, -1);
  assert.match(res.stderr, /cancelled/);
});

test('a signal already aborted starts nothing', async () => {
  const owner = new AbortController();
  owner.abort();
  // A command that does not exist: had it been spawned, the error would say so.
  const nowhere = { cmd: '/no/such/frx', baseArgs: [], label: 'x', source: 'configured' as const };
  const res = await frx.run(nowhere, [], process.cwd(), {
    signal: owner.signal,
  });
  assert.deepStrictEqual(res, { code: -1, stdout: '', stderr: 'cancelled' });
});

test('a run that answers in time is what it said', async () => {
  const quick = { ...hangs, baseArgs: ['-e', 'process.stdout.write("ok")'] };
  const owner = new AbortController();
  const res = await frx.run(quick, [], process.cwd(), { timeoutMs: 10_000, signal: owner.signal });
  assert.deepStrictEqual([res.code, res.stdout], [0, 'ok']);
  // Aborting after the answer changes nothing: the run has already settled.
  owner.abort();
});
