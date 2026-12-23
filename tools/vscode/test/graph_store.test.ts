// The session's graph: one `frx graph` per change, shared by the tree, the Map
// and the pickers, announced only by the newest read.
import { FAKE_INV, stub } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import resolve = require('../src/resolve');
import queries = require('../src/queries');
import { GraphStore } from '../src/graph_store';
import type { AppGraph } from '../src/queries';

const graph = (name: string): AppGraph => ({
  nodes: [{ id: `substate:${name}`, kind: 'substate', name }],
  edges: [],
  unresolved: [],
  orphans: [],
});

/** Each `frx graph` returns a promise the test settles. */
function scripted(): ((g: AppGraph | null) => void)[] {
  const reads: ((g: AppGraph | null) => void)[] = [];
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(queries, 'graph', () => new Promise<AppGraph | null>((r) => reads.push(r)));
  return reads;
}

const tick = (): Promise<void> => new Promise((r) => setImmediate(r));

test('one read serves every asker until the next refresh', async () => {
  const reads = scripted();
  const store = new GraphStore({} as any, '/repo');
  const a = store.current();
  const b = store.current();
  await tick();
  reads[0](graph('a'));
  assert.strictEqual(await a, await b);
  assert.strictEqual(reads.length, 1);
  assert.strictEqual(store.latest, await a);
});

test('a read that lands after a newer one started is not announced', async () => {
  const reads = scripted();
  const store = new GraphStore({} as any, '/repo');
  const seen: (AppGraph | null)[] = [];
  store.onDidChange((g) => seen.push(g));

  void store.refresh();
  void store.refresh();
  await tick();
  reads[1](graph('new'));
  await tick();
  reads[0](graph('old'));
  await tick();

  assert.deepStrictEqual(seen.map((g) => g?.nodes[0].name), ['new']);
  assert.strictEqual(store.latest?.nodes[0].name, 'new');
});

test('no frx is a graph of null, said to whoever listens', async () => {
  stub(resolve, 'resolveFrx', async () => null);
  const store = new GraphStore({} as any, '/repo');
  const seen: (AppGraph | null)[] = [];
  store.onDidChange((g) => seen.push(g));
  assert.strictEqual(await store.refresh(), null);
  await tick();
  assert.deepStrictEqual(seen, [null]);
});

test('a failed read is read again when asked, and one in flight is not doubled', async () => {
  // A window opened with a wrong `frx.path` read null first, and that null was
  // what the Map and every picker got for the rest of the session.
  const reads = scripted();
  const store = new GraphStore({} as any, '/repo');
  const first = store.current();
  const waiting = store.current();
  await tick();
  assert.strictEqual(reads.length, 1, 'the read in flight serves both askers');
  reads[0](null);
  assert.strictEqual(await first, null);
  assert.strictEqual(await waiting, null);

  const again = store.current();
  await tick();
  assert.strictEqual(reads.length, 2, 'the failure is not kept as the answer');
  reads[1](graph('fixed'));
  assert.strictEqual((await again)?.nodes[0].name, 'fixed');

  void store.current();
  await tick();
  assert.strictEqual(reads.length, 2, 'a read that landed is kept');
});

test('an unchanged graph is the same object, and is not announced again', async () => {
  let name = 'a';
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(frx, 'run', async () => ({ code: 0, stdout: JSON.stringify(graph(name)), stderr: '' }));
  const store = new GraphStore({} as any, '/repo');
  let announced = 0;
  store.onDidChange(() => announced++);

  const first = await store.refresh();
  await tick();
  assert.strictEqual(await store.refresh(), first, 'not parsed a second time');
  await tick();
  assert.strictEqual(announced, 1);

  name = 'b';
  assert.strictEqual((await store.refresh())?.nodes[0].name, 'b');
  await tick();
  assert.strictEqual(announced, 2);
});
