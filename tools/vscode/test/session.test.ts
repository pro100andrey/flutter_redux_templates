// The project session: one owner for everything that is about one root, and
// replaced whole when the workspace's project changes.
//
// Before it, the tree, the watch and the code lenses kept the root they were
// built with while the audit, the Map and the Flow view re-resolved — so after
// a change of folders the Problems panel and the tree could be about two
// different apps, and a watch kept building one that was no longer open.
import { FAKE_INV, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import * as fs from 'node:fs';
import * as os from 'node:os';
import * as path from 'node:path';
import resolve = require('../src/resolve');
import queries = require('../src/queries');
import { ProjectSession, SessionHost } from '../src/session';
import { FrxWatch } from '../src/watch';

class FakeSession {
  disposed = false;
  constructor(readonly root: string) {}
  dispose(): void {
    this.disposed = true;
  }
}

function host(roots: (string | null)[]) {
  const opened: FakeSession[] = [];
  let i = 0;
  const h = new SessionHost(
    (root) => {
      const s = new FakeSession(root);
      opened.push(s);
      return s;
    },
    () => roots[Math.min(i++, roots.length - 1)],
  );
  return { h, opened };
}

test('the same project keeps its session', () => {
  const { h, opened } = host(['/a', '/a']);
  const first = h.sync();
  const second = h.sync();
  assert.strictEqual(first, second);
  assert.strictEqual(opened.length, 1);
});

test('a different project replaces the session whole', () => {
  const { h, opened } = host(['/a', '/b']);
  h.sync();
  const now = h.sync();
  assert.strictEqual(opened[0].disposed, true, 'nothing of the old project outlives it');
  assert.strictEqual(now?.root, '/b');
});

test('no project closes the session, and one arriving later opens it', () => {
  const { h, opened } = host(['/a', null, '/a']);
  h.sync();
  assert.strictEqual(h.sync(), null);
  assert.strictEqual(opened[0].disposed, true);
  assert.strictEqual(h.sync()?.root, '/a');
  assert.strictEqual(opened.length, 2);
});

// --- the real session, over the stub ------------------------------------------

function project(): string {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'frx_session_'));
  fs.writeFileSync(path.join(root, 'pubspec.yaml'), 'name: r\nworkspace:\n  - app\n');
  return root;
}

/** Captures the folder watchers' change handlers as the session registers them. */
function captureWatchers(): ((uri: any) => void)[] {
  const handlers: ((uri: any) => void)[] = [];
  stub(vscode.workspace, 'createFileSystemWatcher', () => ({
    onDidCreate: (h: any) => handlers.push(h),
    onDidChange: (h: any) => handlers.push(h),
    onDidDelete: (h: any) => handlers.push(h),
    dispose() {},
  }));
  return handlers;
}

function offline(): void {
  stub(resolve, 'resolveFrx', async () => null);
  stub(resolve, 'resolveDart', async () => null);
}

const context = () =>
  ({
    subscriptions: [],
    workspaceState: { get: (_k: string, d: unknown) => d, update: async () => undefined },
  }) as any;

test('build_runner output does not refresh; a source change does, once', async () => {
  offline();
  const handlers = captureWatchers();
  const session = new ProjectSession(context(), project());
  await session.refresh(); // the one at open
  let refreshes = 0;
  session.graph.refresh = async () => (refreshes++, null);

  const change = handlers[1];
  for (const f of ['state.g.dart', 'state.freezed.dart', 'app_router.gr.dart']) {
    change(vscode.Uri.file(path.join(session.root, 'business/lib/redux/p', f)));
  }
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 0, 'a build cycle writes dozens of these');

  change(vscode.Uri.file(path.join(session.root, 'business/lib/redux/p/state.dart')));
  change(vscode.Uri.file(path.join(session.root, 'business/lib/redux/p/actions.dart')));
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 1);
  session.dispose();
});

test('a file created in a sibling folder is not this project\'s', async () => {
  // `/x/app2` starts with `/x/app`: a string prefix called it inside.
  offline();
  captureWatchers();
  let created: (e: any) => void = () => {};
  stub(vscode.workspace, 'onDidCreateFiles', (h: (e: any) => void) => ((created = h), { dispose() {} }));
  const session = new ProjectSession(context(), project());
  await session.refresh();
  let refreshes = 0;
  session.graph.refresh = async () => (refreshes++, null);

  created({ files: [vscode.Uri.file(`${session.root}2/business/lib/redux/p/state.dart`)] });
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 0);

  created({ files: [vscode.Uri.file(`${session.root}/business/lib/redux/p/state.dart`)] });
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 1);
  session.dispose();
});

test('closing a session stops the reads it has in flight', async () => {
  // A hung `frx graph` held the refresh behind it for good, and nothing a
  // session owned was stopped when it closed.
  captureWatchers();
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(resolve, 'resolveDart', async () => null);
  const signals: AbortSignal[] = [];
  const hang = (_inv: unknown, _root: string, signal: AbortSignal) => {
    signals.push(signal);
    return new Promise(() => {});
  };
  stub(queries, 'graph', hang);
  stub(queries, 'doctor', hang);
  const session = new ProjectSession(context(), project());
  await new Promise((r) => setImmediate(r));

  assert.strictEqual(signals.length, 2, 'the tree and the audit are both reading');
  assert.ok(signals.every((s) => !s.aborted));
  session.dispose();
  assert.ok(signals.every((s) => s.aborted), 'both are stopped with it');
});

test('a closed session leaves nothing on screen', async () => {
  offline();
  captureWatchers();
  vscode._statusBar = [];
  const session = new ProjectSession(context(), project());
  await session.refresh();
  assert.strictEqual(vscode._statusBar.length, 2, 'the watch chip and the doctor chip');

  session.dispose();

  assert.deepStrictEqual(vscode._statusBar, []);
});

test('every package the graph reads is watched, and only its sources count', async () => {
  // The graph reads the persistor, the pages in ui and consumers across app;
  // the watchers covered the state, the router and the connectors only.
  offline();
  const patterns: string[] = [];
  const handlers: ((uri: any) => void)[] = [];
  stub(vscode.workspace, 'createFileSystemWatcher', (p: any) => {
    patterns.push(p.pattern);
    return {
      onDidCreate: (h: any) => handlers.push(h),
      onDidChange: (h: any) => handlers.push(h),
      onDidDelete: (h: any) => handlers.push(h),
      dispose() {},
    };
  });
  const session = new ProjectSession(context(), project());
  await session.refresh();
  let refreshes = 0;
  session.graph.refresh = async () => (refreshes++, null);

  assert.deepStrictEqual([...patterns].sort(), ['app/lib/**', 'business/lib/**', 'ui/lib/**']);
  const change = handlers[1];
  change(vscode.Uri.file(path.join(session.root, 'app/lib/l10n/app_en.arb')));
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 0, 'a translation file is not a graph source');

  change(vscode.Uri.file(path.join(session.root, 'business/lib/persistor.dart')));
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 1);

  change(vscode.Uri.file(path.join(session.root, 'ui/lib/pages/home')));
  await new Promise((r) => setTimeout(r, 900));
  assert.strictEqual(refreshes, 2, 'a folder going away is how a deleted page is reported');
  session.dispose();
});

test('pointing frx.path somewhere new reads the graph again', async () => {
  // A read that failed for want of a runnable frx has no source file whose
  // change would retry it.
  offline();
  captureWatchers();
  let changed: (e: any) => void = () => {};
  stub(vscode.workspace, 'onDidChangeConfiguration', (h: (e: any) => void) => ((changed = h), { dispose() {} }));
  const session = new ProjectSession(context(), project());
  await session.refresh();
  let refreshes = 0;
  session.graph.refresh = async () => (refreshes++, null);
  const tick = () => new Promise((r) => setImmediate(r));

  changed({ affectsConfiguration: (key: string) => key === 'frx.runBuildRunner' });
  await tick();
  assert.strictEqual(refreshes, 0, 'a setting frx runs regardless of');
  changed({ affectsConfiguration: (key: string) => key === 'frx.path' });
  await tick();
  assert.strictEqual(refreshes, 1);
  session.dispose();
});

test('a leftover watch is reaped only while the watch is on', async () => {
  offline();
  captureWatchers();
  let reaps = 0;
  stub(FrxWatch.prototype, 'reapStaleWatch', async () => void reaps++);
  stub(FrxWatch.prototype, 'resume', async () => undefined);

  new ProjectSession(context(), project()).dispose();
  assert.strictEqual(reaps, 0, '`build_runner stop` would end a watch run in a terminal');

  const on = context();
  on.workspaceState.get = () => true;
  new ProjectSession(on, project()).dispose();
  assert.strictEqual(reaps, 1);
});

test('the panel has two sections, and the count of problems is on its icon', async () => {
  captureWatchers();
  stub(resolve, 'resolveFrx', async () => FAKE_INV);
  stub(resolve, 'resolveDart', async () => null);
  stub(queries, 'graph', async () => null);
  stub(queries, 'doctor', async () => ({ findings: [{ severity: 'error', message: 'm', file: null, fix: null }] }));
  const views: Record<string, any> = {};
  stub(vscode.window, 'createTreeView', (id: string) => (views[id] = { dispose() {} }));
  const session = new ProjectSession(context(), project());
  await session.refresh();
  assert.deepStrictEqual(Object.keys(views).sort(), ['frx.health', 'frx.tree']);
  assert.strictEqual(views['frx.health'].badge.value, 1);
  session.dispose();
});
