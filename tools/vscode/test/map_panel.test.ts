// The FRX Map's panel around the session's graph: what it shows when a read
// fails, what happens when the panel or a newer read gets there first, that it
// redraws when the graph changes rather than only when asked — in place, and
// only when something changed — and that it follows the session.
import { FAKE_INV, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import resolve = require('../src/resolve');
import queries = require('../src/queries');
import { GraphStore } from '../src/graph_store';
import { followSession, showMap } from '../src/map/panel';
import type { AppGraph } from '../src/queries';

const GRAPH: AppGraph = {
  nodes: [{ id: 'substate:profile', kind: 'substate', name: 'profile', type: 'ProfileState' } as any],
  edges: [],
  unresolved: [],
  orphans: [],
};

const FRESH: AppGraph = { ...GRAPH, nodes: [{ ...GRAPH.nodes[0], id: 'substate:fresh', name: 'fresh' }] };

/**
 * A webview panel as far as the Map drives one: `close()` is the user closing
 * it, `show(false)` hiding it behind another tab. What the page is sent is
 * kept — every page load (`loads`, one per `html` assigned) and every message
 * posted to the page as it stands (`posted`).
 */
function fakePanel() {
  const disposers: (() => void)[] = [];
  const viewState: (() => void)[] = [];
  let html = '';
  const panel = {
    visible: true,
    loads: 0,
    posted: [] as any[],
    webview: {
      get html() {
        return html;
      },
      set html(next: string) {
        html = next;
        panel.loads++;
      },
      cspSource: '',
      asWebviewUri: (u: any) => u,
      onDidReceiveMessage: (h: (m: any) => void) => ((panel.send = h), { dispose() {} }),
      postMessage: async (m: any) => (panel.posted.push(m), true),
    },
    /** What the page posts — `{ type: 'refresh' }` is the ↻ button. */
    send: (_m: any) => {},
    reveal() {},
    onDidDispose: (h: () => void) => (disposers.push(h), { dispose() {} }),
    onDidChangeViewState: (h: () => void) => (viewState.push(h), { dispose() {} }),
    show(visible: boolean) {
      panel.visible = visible;
      for (const h of viewState) h();
    },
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
  const roots: string[] = [];
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(queries, 'graph', (_inv: unknown, root: string) => {
    roots.push(root);
    return new Promise<AppGraph | null>((r) => reads.push(r));
  });
  const errors: string[] = [];
  stub(vscode.window, 'showErrorMessage', async (m: string) => void errors.push(m));
  return { panels, reads, roots, errors, store: new GraphStore(context, '/repo') };
}

const tick = (): Promise<void> => new Promise((r) => setImmediate(r));

/** The names of the substates in the last picture posted to [panel]. */
const lastPosted = (panel: ReturnType<typeof fakePanel>): string[] =>
  panel.posted[panel.posted.length - 1]?.picture.state.map((n: any) => n.title) ?? [];

/** Open the Map and let its first read land with [graph]. */
async function opened(s: ReturnType<typeof setup>, graph: AppGraph = GRAPH) {
  const shown = showMap(context, s.store);
  await tick();
  s.reads[s.reads.length - 1](graph);
  await shown;
  return s.panels[0];
}

test('a failed read says so and keeps the last picture, rather than drawing an empty app', async () => {
  const s = setup();
  const panel = await opened(s);
  const drawn = panel.webview.html;
  assert.match(drawn, /profile/);

  panel.send({ type: 'refresh' });
  await tick();
  s.reads[1](null);
  await tick();

  assert.strictEqual(panel.webview.html, drawn, 'the previous picture stays');
  assert.deepStrictEqual(panel.posted, [], 'and nothing is sent in its place');
  assert.match(s.errors[0] ?? '', /could not read the app graph/);
  panel.close();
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

test('a failing read lands silently for a closed Map, or behind a newer read', async () => {
  // Seconds on the `dart run` fallback: the popup arrived for a Map that was
  // gone, or for a read a newer one had already answered.
  const s = setup();
  const shown = showMap(context, s.store);
  await tick();
  s.panels[0].close();
  s.reads[0](null);
  await shown;
  assert.deepStrictEqual(s.errors, [], 'closed');

  const again = showMap(context, s.store);
  await tick();
  void s.store.refresh(); // a change on disk while the Map's read runs
  await tick();
  s.reads[1](null);
  await tick();
  assert.deepStrictEqual(s.errors, [], 'superseded');
  s.reads[2](GRAPH);
  await again;
  await tick();
  assert.match(s.panels[1].webview.html, /profile/);
  s.panels[1].close();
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

test('the open Map redraws when the graph changes, without being asked, in place', async () => {
  // The session refreshes the store on every change on disk; the Map used to
  // read again only on the next open or ↻ — and then reloaded the whole page.
  const s = setup();
  const panel = await opened(s);

  void s.store.refresh();
  await tick();
  s.reads[1](FRESH);
  await tick();

  assert.deepStrictEqual(lastPosted(panel), ['fresh']);
  assert.strictEqual(panel.loads, 1, 'posted to the page, which is not loaded again');
  assert.deepStrictEqual(s.errors, []);
  panel.close();
});

test('a graph that has not changed is not sent again', async () => {
  // Three refreshes of the same graph were four page loads, each resetting the
  // scroll and every open list.
  const s = setup();
  const panel = await opened(s);
  for (let i = 1; i <= 3; i++) {
    void s.store.refresh();
    await tick();
    s.reads[i]({ ...GRAPH });
    await tick();
  }
  assert.strictEqual(panel.loads, 1);
  assert.deepStrictEqual(panel.posted, []);
  panel.close();
});

test('a hidden Map is sent nothing, and draws what changed when shown again', async () => {
  const s = setup();
  const panel = await opened(s);
  panel.show(false);

  void s.store.refresh();
  await tick();
  s.reads[1](FRESH);
  await tick();
  assert.deepStrictEqual(panel.posted, [], 'a page nobody sees lays itself out at no size');

  panel.show(true);
  assert.deepStrictEqual(lastPosted(panel), ['fresh']);
  assert.strictEqual(panel.loads, 1);
  panel.close();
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

test('opening the Map after a failed read reads again', async () => {
  // A wrong `frx.path` at startup, fixed since: the Map used to show the
  // startup failure for good.
  const s = setup();
  const read = s.store.refresh();
  await tick();
  s.reads[0](null);
  await read;

  const panel = await opened(s);
  assert.strictEqual(s.reads.length, 2);
  assert.match(panel.webview.html, /profile/);
  assert.deepStrictEqual(s.errors, []);
  panel.close();
});

test('the open Map follows the session that replaced its own', async () => {
  // It stayed on the closed session's store: ↻ read with an aborted signal,
  // and the picture never moved to the new project.
  const s = setup();
  const panel = await opened(s);
  const next = new GraphStore(context, '/other');
  const firstRead = next.refresh();
  followSession(context, next);
  await tick();
  s.reads[1](FRESH);
  await firstRead;
  await tick();
  assert.deepStrictEqual(lastPosted(panel), ['fresh'], 'the new project is drawn');

  void s.store.refresh(); // the old store, which nothing should hear any more
  await tick();
  s.reads[2](GRAPH);
  await tick();
  assert.deepStrictEqual(lastPosted(panel), ['fresh']);

  panel.send({ type: 'refresh' });
  await tick();
  assert.strictEqual(s.roots[s.roots.length - 1], '/other', '↻ reads the live project');
  s.reads[3](FRESH);
  await tick();
  assert.deepStrictEqual(s.errors, []);
  panel.close();
});

test('what was asked for is shown once there is a picture to show it in, and once', async () => {
  const s = setup();
  const shown = showMap(context, s.store, { id: 'substate:profile', tab: 'state' });
  await tick();
  assert.deepStrictEqual(s.panels[0].posted, [], 'nothing is drawn yet');
  s.reads[0](GRAPH);
  await shown;
  const show = { type: 'show', id: 'substate:profile', tab: 'state' };
  assert.deepStrictEqual(s.panels[0].posted, [show]);

  // Open already: the row is shown in the picture that is there.
  await showMap(context, s.store, { id: 'substate:profile', tab: 'state' });
  assert.deepStrictEqual(s.panels[0].posted, [show, show]);
  await showMap(context, s.store);
  assert.strictEqual(s.panels[0].posted.length, 2, 'the Map opened by name stays where the reader left it');
  s.panels[0].close();
});

test('the page asks for what its views are drawn from, and gets it from the project it follows', async () => {
  const s = setup();
  const panel = await opened(s);
  const asked: unknown[] = [];
  const routes = { pages: [], edges: [] };
  const flow = { page: 'logIn', useCases: [], actions: {} };
  stub(queries, 'routes', async (_inv: unknown, root: string) => (asked.push(['routes', root]), routes));
  stub(queries, 'flow', async (_inv: unknown, page: string, root: string) => (asked.push([page, root]), flow));
  panel.send({ type: 'routes' });
  panel.send({ type: 'flow', page: 'logIn' });
  await tick();
  await tick();
  assert.deepStrictEqual(asked, [['routes', '/repo'], ['logIn', '/repo']]);
  assert.deepStrictEqual(panel.posted, [{ type: 'routes', routes }, { type: 'flow', page: 'logIn', flow }]);
  panel.close();
});

test('an answer for a project the Map no longer follows is dropped; no frx is an answer of nothing', async () => {
  const s = setup();
  const panel = await opened(s);
  let land = (_r: unknown) => {};
  stub(queries, 'routes', () => new Promise((r) => (land = r)));
  panel.send({ type: 'routes' });
  await tick();
  followSession(context, new GraphStore(context, '/other'));
  land({ pages: [], edges: [] });
  await tick();
  assert.deepStrictEqual(panel.posted, []);

  stub(resolve, 'resolveFrx', async () => null);
  panel.send({ type: 'flow', page: 'logIn' });
  await tick();
  assert.deepStrictEqual(panel.posted, [{ type: 'flow', page: 'logIn', flow: null }]);
  panel.close();
});
