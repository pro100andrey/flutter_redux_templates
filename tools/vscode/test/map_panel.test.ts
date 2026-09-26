// The FRX Map's panel around the session's graph: what it shows when a read
// fails, what happens when the panel or a newer read gets there first, and that
// it redraws when the graph changes rather than only when asked.
import { FAKE_INV, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import queries = require('../src/queries');
import { GraphStore } from '../src/graph_store';
import { showMap } from '../src/map';
import type { AppGraph } from '../src/queries';

const GRAPH: AppGraph = {
  nodes: [{ id: 'substate:profile', kind: 'substate', name: 'profile', type: 'ProfileState' } as any],
  edges: [],
  unresolved: [],
  orphans: [],
};

const FRESH: AppGraph = { ...GRAPH, nodes: [{ ...GRAPH.nodes[0], id: 'substate:fresh', name: 'fresh' }] };

/** A webview panel as far as the Map drives one; `close()` is the user closing it. */
function fakePanel() {
  const disposers: (() => void)[] = [];
  const panel = {
    webview: {
      html: '',
      cspSource: '',
      asWebviewUri: (u: any) => u,
      onDidReceiveMessage: (h: (m: any) => void) => ((panel.send = h), { dispose() {} }),
    },
    /** What the page posts — `{ type: 'refresh' }` is the ↻ button. */
    send: (_m: any) => {},
    reveal() {},
    onDidDispose: (h: () => void) => (disposers.push(h), { dispose() {} }),
    close() {
      for (const h of disposers) h();
    },
  };
  return panel;
}

const context = { extensionUri: vscode.Uri.file('/ext') } as any;

/** Scripts the reads: each `frx graph` returns a promise settled by the test. */
function setup() {
  const panels: ReturnType<typeof fakePanel>[] = [];
  stub(vscode.window, 'createWebviewPanel', () => {
    const p = fakePanel();
    panels.push(p);
    return p;
  });
  const reads: ((g: AppGraph | null) => void)[] = [];
  stub(frx, 'resolveFrx', async () => FAKE_INV);
  stub(queries, 'graph', () => new Promise<AppGraph | null>((r) => reads.push(r)));
  const errors: string[] = [];
  stub(vscode.window, 'showErrorMessage', async (m: string) => void errors.push(m));
  return { panels, reads, errors, store: new GraphStore(context, '/repo') };
}

const tick = (): Promise<void> => new Promise((r) => setImmediate(r));

test('a failed read says so and keeps the last picture, rather than drawing an empty app', async () => {
  const s = setup();
  const first = showMap(context, s.store);
  await tick();
  s.reads[0](GRAPH);
  await first;
  const drawn = s.panels[0].webview.html;
  assert.match(drawn, /profile/);

  s.panels[0].send({ type: 'refresh' });
  await tick();
  s.reads[1](null);
  await tick();

  assert.strictEqual(s.panels[0].webview.html, drawn, 'the previous picture stays');
  assert.match(s.errors[0] ?? '', /could not read the app graph/);
  s.panels[0].close();
});

test('a first read that fails shows why instead of "none"', async () => {
  const s = setup();
  const shown = showMap(context, s.store);
  await tick();
  s.reads[0](null);
  await shown;

  assert.match(s.panels[0].webview.html, /could not read the app graph/);
  assert.strictEqual(s.errors.length, 1);
  s.panels[0].close();
});

test('closing the Map while it loads is not an error', async () => {
  const s = setup();
  const shown = showMap(context, s.store);
  await tick();
  s.panels[0].close();
  s.reads[0](GRAPH);

  await assert.doesNotReject(shown);
  assert.strictEqual(s.panels[0].webview.html, '', 'nothing is drawn into a closed panel');
});

test('an older read landing after a newer one does not draw over it', async () => {
  const s = setup();
  const shown = showMap(context, s.store);
  await tick();
  void s.store.refresh(); // a change on disk while the first read runs
  await tick();

  s.reads[1](FRESH);
  await tick();
  s.reads[0](GRAPH);
  await shown;

  assert.match(s.panels[0].webview.html, /fresh/);
  assert.strictEqual(s.panels.length, 1, 'one panel for both reads');
  s.panels[0].close();
});

test('the open Map redraws when the graph changes, without being asked', async () => {
  // The session refreshes the store on every change on disk; the Map used to
  // read again only on the next open or ↻.
  const s = setup();
  const shown = showMap(context, s.store);
  await tick();
  s.reads[0](GRAPH);
  await shown;

  void s.store.refresh();
  await tick();
  s.reads[1](FRESH);
  await tick();

  assert.match(s.panels[0].webview.html, /fresh/);
  assert.deepStrictEqual(s.errors, []);
  s.panels[0].close();
});

test('opening the Map on a graph already read draws it without reading again', async () => {
  const s = setup();
  const read = s.store.refresh();
  await tick();
  s.reads[0](GRAPH);
  await read;

  await showMap(context, s.store);

  assert.strictEqual(s.reads.length, 1, 'the tree\'s read is the Map\'s');
  assert.match(s.panels[0].webview.html, /profile/);
  s.panels[0].close();
});
