import { stub } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import resolve = require('../src/resolve');
import queries = require('../src/queries');
import tree = require('../src/tree');
import feedback = require('../src/feedback');
import { GraphStore } from '../src/graph_store';
import type { AppGraph, GraphEdge, GraphNode } from '../src/queries';

const SUB = (name: string, type: string, file = `/repo/${name}_state.dart`): GraphNode => ({
  id: `substate:${name}`,
  kind: 'substate',
  name,
  type,
  file,
});

/** async_redux's own slice: composed into the app, with no file of ours. */
const WAIT: GraphNode = { ...SUB('wait', 'Wait'), file: null };

const ACTION = (substate: string, name: string, extra: Partial<GraphNode> = {}): GraphNode => ({
  id: `action:${substate}.${name}`,
  kind: 'action',
  name,
  substate,
  file: `/repo/${substate}/${name}.dart`,
  ...extra,
});

const EDGE = (from: string, to: string, kind: GraphEdge['kind']): GraphEdge => ({ from, to, kind });

const SELECTOR = (substate: string, name: string): GraphNode => ({
  id: `selector:${name}`,
  kind: 'selector',
  name,
  substate,
  file: '/repo/selectors.dart',
});

const PAGE = (name: string, extra: Partial<GraphNode> = {}): GraphNode => ({
  id: `page:${name}`,
  kind: 'page',
  name,
  route: `${name[0].toUpperCase()}${name.slice(1)}Route`,
  file: null,
  ...extra,
});

/** A graph literal with the sections a test does not care about filled in, so it says only what it is about. */
function graphOf(partial: Partial<AppGraph>): AppGraph {
  return { nodes: [], edges: [], unresolved: [], orphans: [], ...partial };
}

/** A provider whose graph is `graph`, counting how often the CLI is read. */
function provider(graph: AppGraph | null): {
  p: tree.FrxTreeProvider;
  store: GraphStore;
  reads: () => number;
} {
  let reads = 0;
  stub(resolve, 'resolveFrx', async () => ({}));
  stub(queries, 'graph', async () => {
    reads++;
    // A new object per read, as a graph that changed is: the store keeps the
    // old one, and says nothing, when the text is the same.
    return graph && { ...graph };
  });
  const store = new GraphStore({} as any, '/repo');
  return { p: new tree.FrxTreeProvider(store), store, reads: () => reads };
}

const groups = (p: tree.FrxTreeProvider) => p.getChildren();
const of = (p: tree.FrxTreeProvider, i: number) =>
  groups(p).then((g) => p.getChildren(g[i]));

test('routeDescription: path alone, and what makes a route special', () => {
  assert.strictEqual(tree.routeDescription(PAGE('home', { path: '/home' })), '/home');
  assert.strictEqual(
    tree.routeDescription(PAGE('splash', { path: '/splash', initial: true })),
    '/splash · initial',
  );
  assert.strictEqual(
    tree.routeDescription(PAGE('logIn', { path: '/login', public: true })),
    '/login · public',
  );
});

test('actionDescription: how it runs, then whether anything reaches it', () => {
  assert.strictEqual(
    tree.actionDescription(
      ACTION('logIn', 'LogInAction', {
        isAsync: true,
        mixins: ['WaitingAction'],
        throwsUserException: true,
      }),
      false,
    ),
    'async · WaitingAction · throws',
  );
  assert.strictEqual(
    tree.actionDescription(ACTION('session', 'SetTokenAction'), true),
    'no dispatcher found',
  );
});

test('state and screens come from the one graph, each group with its count', async () => {
  const { p } = provider(graphOf({
    nodes: [SUB('logIn', 'LogInState'), ACTION('logIn', 'LogInAction'), PAGE('home', { path: '/home' })],
  }));
  assert.deepStrictEqual(
    (await groups(p)).map((i) => [i.label, i.description, i.contextValue]),
    [['State', '1', 'frxState'], ['Screens', '1', 'frxScreens']],
  );
  const [subs, routes] = [await of(p, 0), await of(p, 1)];
  assert.deepStrictEqual(
    subs.map((i) => [i.label, i.description, i.tooltip]),
    [['logIn', '1 action', 'LogInState\nlogIn_state.dart']],
  );
  assert.strictEqual(subs[0].resourceUri?.fsPath, '/repo/logIn_state.dart', 'marked as its file is in the Explorer');
  assert.strictEqual(p.getTreeItem(subs[0]).accessibilityInformation?.label, 'logIn, 1 action', 'read out as shown');
  assert.deepStrictEqual(
    routes.map((i) => [i.label, i.description]),
    [['home', '/home']],
  );
});

test('one CLI read backs the whole tree, and a refresh of the graph re-reads', async () => {
  const { p, store, reads } = provider(graphOf({
    nodes: [SUB('logIn', 'LogInState'), ACTION('logIn', 'LogInAction')],
    orphans: [],
  }));
  const g = await groups(p);
  await p.getChildren(g[0]);
  await p.getChildren(g[1]);
  const subs = await p.getChildren(g[0]);
  await p.getChildren(subs[0]);
  assert.strictEqual(reads(), 1, 'the graph is read once per refresh cycle');

  let asked = 0;
  p.onDidChangeTreeData(() => asked++);
  await store.refresh();
  assert.strictEqual(reads(), 2, 'the refresh re-reads at once, before anything asks');
  assert.strictEqual(asked, 1, 'and tells VSCode to ask again');
  await p.getChildren(g[0]);
  assert.strictEqual(reads(), 2, 'and that read is what the next getChildren serves');
});

test('a substate expands into its own actions and selectors — not another\'s', async () => {
  const { p } = provider(graphOf({
    nodes: [
      SUB('logIn', 'LogInState'),
      SUB('session', 'SessionState'),
      ACTION('logIn', 'SetEmailAction'),
      SELECTOR('logIn', 'SelectLogIn.isWaiting'),
      // The name a flat list could not tell apart — this repo has three.
      ACTION('session', 'SetEmailAction'),
    ],
    orphans: [],
  }));
  const subs = await of(p, 0);
  const children = await p.getChildren(subs[0]);
  assert.deepStrictEqual(
    children.map((i) => i.label),
    ['setEmail', 'isWaiting'],
    'each sheds what the row above and its icon already say',
  );
});

test('a slice that owns nothing does not offer an expand arrow, and async_redux\'s own is not listed', async () => {
  const { p } = provider(graphOf({
    nodes: [SUB('logIn', 'LogInState'), SUB('empty', 'EmptyState'), WAIT, ACTION('logIn', 'LogInAction')],
  }));
  const slices = await of(p, 0);
  assert.deepStrictEqual(slices.map((i) => i.label), ['logIn', 'empty'], '`wait` is not the app\'s to open or change');
  assert.strictEqual(slices[0].collapsibleState, 1, 'Collapsed');
  assert.strictEqual(slices[1].collapsibleState, 0, 'None — there is nothing under it');
});

test('a selector nothing reads is marked with why', async () => {
  const { p } = provider(graphOf({
    nodes: [
      SUB('session', 'SessionState'),
      SELECTOR('session', 'SelectSession.token'),
      SELECTOR('session', 'SelectSession.isAvailable'),
    ],
    orphans: [{ node: 'selector:SelectSession.token', why: 'no reader found' }],
  }));
  const subs = await of(p, 0);
  const [dead, live] = await p.getChildren(subs[0]);
  assert.strictEqual(dead.description, 'no reader found');
  assert.strictEqual((dead.iconPath as any).id, 'warning');
  assert.strictEqual(live.description, '');
  assert.strictEqual((live.iconPath as any).id, 'symbol-property');
});

test('a private step is titled by its file, so two alike stay two rows', async () => {
  const { p } = provider(graphOf({
    nodes: [
      SUB('setup', 'SetupState'),
      ACTION('setup', 'InstallSkillsAction'),
      { ...ACTION('setup', '_AgentWorking'), id: 'action:setup.InstallSkillsAction._AgentWorking' },
      { ...ACTION('setup', '_AgentWorking'), id: 'action:setup.InstallMcpAction._AgentWorking' },
    ],
    orphans: [],
  }));
  const subs = await of(p, 0);
  assert.deepStrictEqual(
    (await p.getChildren(subs[0])).map((i) => i.label),
    ['installSkills', 'installSkills._AgentWorking', 'installMcp._AgentWorking'],
  );
});

test('a substate lists its fields after what acts on it, marking the dead', async () => {
  const { p } = provider(graphOf({
    nodes: [
      { ...SUB('setup', 'SetupState', '/repo/setup_state.dart'), fields: ['step', 'agentErrorOn'] },
      ACTION('setup', 'CheckSetupAction'),
    ],
    orphans: [{ node: 'field:setup.agentErrorOn', why: 'written, no reader found' }],
  }));
  const subs = await of(p, 0);
  const rows = await p.getChildren(subs[0]);
  assert.deepStrictEqual(
    rows.map((i) => [i.label, i.description]),
    [
      ['checkSetup', ''],
      ['step', ''],
      ['agentErrorOn', 'written, no reader found'],
    ],
  );
  assert.strictEqual((rows[2].iconPath as any).id, 'warning');
  assert.strictEqual((rows[1].iconPath as any).id, 'symbol-variable');
  assert.strictEqual(rows[2].frxKind, 'field');
});

test('a substate with fields and nothing else still expands', async () => {
  const { p } = provider(graphOf({ nodes: [{ ...SUB('theme', 'ThemeState'), fields: ['mode'] }] }));
  const [theme] = await of(p, 0);
  assert.strictEqual(theme.collapsibleState, 1, 'Collapsed — its fields are under it');
  assert.deepStrictEqual((await p.getChildren(theme)).map((i) => i.label), ['mode']);
});

test('a field and the selector that hands it over are one row, saying who reads it', async () => {
  // Listed apart, every field of a slice stood in it twice: `email`, `email`.
  const { p } = provider(graphOf({
    nodes: [
      { ...SUB('logIn', 'LogInState'), fields: ['email', 'password', 'tries', 'raw'] },
      ACTION('logIn', 'LogInAction'),
      SELECTOR('logIn', 'SelectLogIn.email'),
      SELECTOR('logIn', 'SelectLogIn.password'),
      SELECTOR('logIn', 'SelectLogIn.tries'),
      SELECTOR('logIn', 'SelectLogIn.isValid'),
      PAGE('logIn'),
      PAGE('home'),
    ],
    edges: [
      EDGE('page:logIn', 'selector:SelectLogIn.email', 'uses'),
      EDGE('page:logIn', 'selector:SelectLogIn.email', 'uses'),
      EDGE('action:logIn.LogInAction', 'selector:SelectLogIn.email', 'uses'),
      EDGE('page:logIn', 'selector:SelectLogIn.password', 'uses'),
      EDGE('page:home', 'selector:SelectLogIn.password', 'uses'),
      EDGE('selector:SelectLogIn.isValid', 'selector:SelectLogIn.password', 'uses'),
    ],
    orphans: [{ node: 'selector:SelectLogIn.tries', why: 'no reader found' }],
  }));
  const [slice] = await of(p, 0);
  const under = await p.getChildren(slice);
  assert.strictEqual(under[1].resourceUri, undefined, 'the state file is not one field’s to be marked by');
  assert.deepStrictEqual(
    under.map((i) => [i.label, i.description, i.contextValue]),
    [
      ['logIn', '', 'frxAction'],
      ['email', 'read by logIn', 'frxField'],
      ['password', 'read by 3', 'frxField'],
      ['tries', 'its selector: no reader found', 'frxField'],
      ['raw', '', 'frxField'],
      ['isValid', '', 'frxSelector'],
    ],
  );
});

test('a screen opens onto where it leads and what it dispatches', async () => {
  const { p } = provider(graphOf({
    nodes: [
      SUB('logIn', 'LogInState'),
      ACTION('logIn', 'SetEmailAction'),
      ACTION('theme', 'SetModeAction'),
      PAGE('logIn', { path: '/login' }),
      PAGE('home'),
    ],
    edges: [
      EDGE('page:logIn', 'page:home', 'navigates'),
      EDGE('page:logIn', 'page:home', 'navigates'),
      EDGE('page:logIn', 'action:logIn.SetEmailAction', 'dispatches'),
      EDGE('page:logIn', 'action:theme.SetModeAction', 'dispatches'),
    ],
  }));
  const [logIn, home] = await of(p, 1);
  assert.strictEqual(home.collapsibleState, 0, 'it leads nowhere and dispatches nothing');
  const rows = await p.getChildren(logIn);
  assert.deepStrictEqual(
    rows.map((i) => [i.label, i.description, (i.iconPath as any).id]),
    [['home', undefined, 'arrow-right'], ['2 actions', 'logIn, theme', 'zap']],
  );
  assert.deepStrictEqual(
    (await p.getChildren(rows[1])).map((i) => [i.label, i.description]),
    [['setEmail', 'logIn'], ['setMode', 'theme']],
  );
});

test('an action nothing dispatches is marked, not hidden', async () => {
  const { p } = provider(graphOf({
    nodes: [
      SUB('session', 'SessionState'),
      ACTION('session', 'SetTokenAction'),
      ACTION('session', 'LogOutAction'),
    ],
    orphans: [{ node: 'action:session.SetTokenAction', why: 'no dispatcher found' }],
  }));
  const subs = await of(p, 0);
  const [orphan, reached] = await p.getChildren(subs[0]);
  assert.strictEqual(orphan.description, 'no dispatcher found');
  assert.strictEqual((orphan.iconPath as any).id, 'warning');
  assert.strictEqual(reached.description, '', 'the reached one carries no marker');
  assert.strictEqual((reached.iconPath as any).id, 'zap');
});

test('empty groups say so; an unreadable CLI says something else', async () => {
  const empty = provider(graphOf({}));
  assert.deepStrictEqual((await of(empty.p, 0)).map((i) => i.label), ['(none)']);

  const broken = provider(null);
  assert.deepStrictEqual(
    (await groups(broken.p)).map((i) => i.label),
    ['(frx unavailable — see FRX output)'],
  );
});

test('selectionAt: 1-based from frx becomes 0-based for the API', () => {
  const sel = feedback.selectionAt({ line: 69, column: 15 }) as any;
  assert.strictEqual(sel.selection.start.line, 68);
  assert.strictEqual(sel.selection.start.character, 14);
  assert.strictEqual(sel.selection.end.line, 68, 'a caret, not a range');
});

test('selectionAt: no position means open the file at its top', () => {
  // An action's file *is* the action — there is nothing to scroll to.
  assert.strictEqual(feedback.selectionAt({}), undefined);
  assert.strictEqual(feedback.selectionAt({ line: 0 }), undefined);
});

test('selectionAt: a line without a column lands at its start, not off it', () => {
  const sel = feedback.selectionAt({ line: 3 }) as any;
  assert.strictEqual(sel.selection.start.character, 0);
});

test('a route carries the page\'s own name, which the CLI resolves, not the Route class', async () => {
  const { p } = provider(graphOf({ nodes: [PAGE('logIn', { path: '/login' })] }));
  const [route] = await of(p, 1);
  assert.strictEqual(route.label, 'logIn');
  assert.match(String(route.tooltip), /^LogInRoute/, 'the class is a hover away');
  assert.strictEqual(route.frxName, 'logIn');
  assert.strictEqual(route.frxKind, 'page');
});

test("the rows an inline action runs on carry the session's project", async () => {
  const { p } = provider(graphOf({ nodes: [{ ...SUB('logIn', 'LogInState'), fields: ['email'] }, PAGE('home')] }));
  const [sub] = await of(p, 0);
  const [route] = await of(p, 1);
  const [field] = await p.getChildren(sub);
  const [state, screens] = await groups(p);
  assert.deepStrictEqual(
    [state, screens, sub, route, field].map((i) => i.frxRoot),
    ['/repo', '/repo', '/repo', '/repo', '/repo'],
  );
  assert.deepStrictEqual([sub.frxId, route.frxId], ['substate:logIn', 'page:home'], 'what the Map is asked to show');
});

test('the tree does not answer a failed read with another read', async () => {
  // `current()` reads again after a failure; the tree redraws on the store's
  // own event, so asking it here would loop for as long as frx is unreadable.
  const { p, store, reads } = provider(null);
  await groups(p);
  assert.strictEqual(reads(), 1);
  await store.refresh();
  await groups(p);
  await groups(p);
  assert.strictEqual(reads(), 2, 'only the refresh read');
});
