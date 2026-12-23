import './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { JSDOM } from 'jsdom';
import { buildHtml } from '../src/map/html';
import { picture } from '../src/map/picture';
import type { AppGraph, GraphEdge, GraphNode } from '../src/queries';

/// The Map page, run.
///
/// `map.test.ts` reads the page as text and pins what the script *says*; this
/// file loads it into a DOM and pins what it *does* — which is the only way to
/// see a regression the text does not show. Two went past the text tests: a
/// redraw handing the placement to the other column on every click, and the
/// pane dropping a relation's trigger when the fold had not moved it. Both
/// were caught by hand, in a browser.
///
/// jsdom lays nothing out: every rectangle is zero, so `fit()` clamps every
/// column to its floor and `place()` finds two columns the same height and
/// leaves both in flow. What is testable here is everything else — what stands
/// around a row, what is said about it, the search, the way back, the wires, the
/// folds, the gaps and what a refresh remembers. Placement stays a browser's to
/// check.

const MEDIA = path.join(__dirname, '..', '..', 'media', 'map');

function graphOf(partial: Partial<AppGraph>): AppGraph {
  return { nodes: [], edges: [], unresolved: [], orphans: [], ...partial };
}
const SUB = (field: string, type: string, ...fields: string[]): GraphNode => ({
  id: `substate:${field}`,
  kind: 'substate',
  name: field,
  type,
  ...(fields.length ? { fields } : {}),
  file: `/repo/business/lib/redux/${field}/models/${field}_state.dart`,
});
const ACTION = (sub: string, name: string): GraphNode => ({
  id: `action:${sub}.${name}`,
  kind: 'action',
  name,
  substate: sub,
  file: `/repo/business/lib/redux/${sub}/actions/x.dart`,
});
const SELECTOR = (sub: string, getter: string): GraphNode => ({
  id: `selector:Select${sub}.${getter}`,
  kind: 'selector',
  name: `Select${sub}.${getter}`,
  substate: sub,
  file: '/repo/business/lib/redux/selectors.dart',
});
const PAGE = (name: string, path: string): GraphNode => ({
  id: `page:${name}`,
  kind: 'page',
  name,
  path,
  file: `/repo/app/lib/connectors/${name}_page_connector.dart`,
});
const CONSUMER = (name: string): GraphNode => ({
  id: `consumer:${name}`,
  kind: 'consumer',
  name,
  file: `/repo/app/lib/connectors/${name}.dart`,
});
const edge = (from: string, to: string, kind: GraphEdge['kind'], via?: string): GraphEdge => ({
  from,
  to,
  kind,
  via,
});

/** What the page asked the editor to remember, and what it was handed. */
interface Host {
  state: any;
  posted: any[];
}

/**
 * The page as the webview would run it, over `graph`, with the editor's API
 * stubbed: `getState` answers `state`, and `setState`/`postMessage` are kept.
 */
function load(graph: AppGraph, state: any = null): { window: any; document: any; host: Host } {
  const host: Host = { state, posted: [] };
  let html = buildHtml(picture(graph, '/repo'));
  // The script inline rather than fetched, and no stylesheet or CSP: jsdom
  // runs scripts it is given and lays out nothing, so neither would add a
  // thing the tests could see.
  html = html
    .replace(/<meta http-equiv="Content-Security-Policy"[\s\S]*?\/>/, '')
    .replace(/<link rel="stylesheet"[^>]*\/>/, '')
    // One inline script per file, sharing a global scope as the loaded ones do.
    .replace(/<script nonce="[^"]*" src="([^"]+)"><\/script>/g, (_tag, name: string) => {
      return `<script>${fs.readFileSync(path.join(MEDIA, name), 'utf8')}</script>`;
    });
  const dom = new JSDOM(html, {
    runScripts: 'dangerously',
    pretendToBeVisual: true,
    beforeParse(window) {
      (window as any).acquireVsCodeApi = () => ({
        getState: () => host.state,
        setState: (s: any) => (host.state = s),
        postMessage: (m: any) => host.posted.push(m),
      });
    },
  });
  return { window: dom.window, document: dom.window.document, host };
}

/** A picture with the shapes the card and the wires have to get right. */
function typical(): AppGraph {
  return graphOf({
    nodes: [
      SUB('logIn', 'LogInState'),
      SUB('session', 'SessionState'),
      PAGE('logIn', '/login'),
      PAGE('registration', '/register'),
      ACTION('logIn', 'LogInAction'),
      ACTION('session', 'SetTokenAction'),
      ACTION('session', 'ClearTokenAction'),
      SELECTOR('logIn', 'email'),
    ],
    edges: [
      // Two actions of one substate through one callback: one line, said once.
      edge('page:logIn', 'action:session.SetTokenAction', 'dispatches', 'onSubmit'),
      edge('page:logIn', 'action:session.ClearTokenAction', 'dispatches', 'onSubmit'),
      // The same page reads the substate it dispatches into: still one line.
      edge('page:logIn', 'selector:SelectlogIn.email', 'uses'),
      edge('page:logIn', 'action:logIn.LogInAction', 'dispatches', 'onSubmit'),
      // A relation the fold never touches, carrying a trigger of its own.
      edge('page:logIn', 'page:registration', 'navigates', 'onPressedRegister'),
      edge('page:registration', 'page:logIn', 'navigates', 'onPressedBackToLogin'),
    ],
  });
}

/** A slice with one field, set by one action and read by two connectors through its getter. */
function loop(): AppGraph {
  return graphOf({
    nodes: [
      SUB('layout', 'LayoutState', 'details', 'width'),
      ACTION('layout', 'SetDetailsAction'),
      ACTION('layout', 'SetWidthAction'),
      SELECTOR('layout', 'details'),
      PAGE('console', '/'),
      CONSUMER('SettingsVms'),
      CONSUMER('ListConnector'),
    ],
    edges: [
      edge('page:console', 'action:layout.SetDetailsAction', 'dispatches', 'onToggle'),
      edge('consumer:ListConnector', 'action:layout.SetWidthAction', 'dispatches', 'onDrag'),
      edge('action:layout.SetDetailsAction', 'substate:layout', 'writes', 'layout.details'),
      edge('action:layout.SetWidthAction', 'substate:layout', 'writes', 'layout.width'),
      edge('selector:Selectlayout.details', 'substate:layout', 'reads', 'layout.details'),
      edge('page:console', 'selector:Selectlayout.details', 'uses'),
      edge('consumer:SettingsVms', 'selector:Selectlayout.details', 'uses'),
      edge('consumer:ListConnector', 'substate:layout', 'reads', 'layout.width'),
    ],
  });
}

const rows = (document: any) => [...document.querySelectorAll('.node')].map((n: any) => n.dataset.id);
const wires = (document: any) => [...document.querySelectorAll('#wires path.wire')];
const hover = (window: any, el: any) =>
  el.dispatchEvent(new window.MouseEvent('mouseover', { bubbles: true }));
const click = (window: any, el: any) => el.dispatchEvent(new window.MouseEvent('click', { bubbles: true }));
const text = (el: any) => el.textContent.replace(/\s+/g, ' ').trim();
const says = (document: any) => text(document.getElementById('says'));
const send = (window: any, data: any) => window.dispatchEvent(new window.MessageEvent('message', { data }));
/** The rows beside the middle one, by the heading they stand under. */
const beside = (document: any): Record<string, string[]> =>
  Object.fromEntries(
    [...document.querySelectorAll('#card .side h2')].map((h: any) => [
      h.firstChild.textContent,
      [...h.nextElementSibling.querySelectorAll('.near')].map((n: any) => n.dataset.id),
    ]),
  );
const middle = (document: any) => document.querySelector('#card h1').textContent;
const crumbs = (document: any) => [...document.querySelectorAll('#trail .crumb')].map((c: any) => c.textContent);
/** Standing on `row` in *State*, with the page loaded that way. */
const on = (row: string, item?: string) => ({ tab: 'state', all: false, trail: [{ row, item }] });
const EVERY = { all: true };

test('the reader starts on the screen with most to it, and a click on a neighbour goes there', () => {
  const { window, document, host } = load(typical());
  assert.strictEqual(middle(document), 'logIn');
  assert.deepStrictEqual(beside(document), {
    Reads: ['substate:logIn'],
    'Reached from': ['page:registration'],
    Changes: ['substate:session', 'substate:logIn'],
    'Leads to': ['page:registration'],
  });
  click(window, document.querySelector('#card [data-id="substate:session"]'));
  assert.strictEqual(middle(document), 'session');
  assert.deepStrictEqual(beside(document), { 'Changed by': ['page:logIn'] });
  assert.deepStrictEqual(crumbs(document), ['logIn', 'session']);
  assert.deepEqual(host.state.trail, [{ row: 'page:logIn' }, { row: 'substate:session' }], 'remembered');
  click(window, document.getElementById('back'));
  assert.strictEqual(middle(document), 'logIn');
  assert.ok(document.getElementById('back').disabled, 'nowhere further back');
});

test('a slice lists what it holds: a field and its getter are one, and each says how many use it', () => {
  const { document } = load(loop(), on('substate:layout'));
  const listed = [...document.querySelectorAll('#card .middle .item')].map((i: any) => text(i));
  assert.deepStrictEqual(listed, ['setDetails1', 'setWidth1', 'details2', 'width1']);
  assert.deepStrictEqual(beside(document), {
    'Changed by': ['page:console', 'consumer:ListConnector'].sort().reverse(),
    'Read by': ['page:console', 'consumer:ListConnector', 'consumer:SettingsVms'].sort((a, b) =>
      a.split(':')[1].localeCompare(b.split(':')[1])),
  });
});

test('a thing on the card is followed both ways: who sets it off, what it writes, who reads that', () => {
  const { window, document } = load(loop(), on('substate:layout'));
  const item = (id: string) => document.querySelector(`#card [data-item="${id}"]`);
  hover(window, item('action:layout.SetDetailsAction'));
  assert.strictEqual(
    says(document),
    'setDetails: dispatched by console (onToggle); writes details, which is read by console and SettingsVms',
  );
  assert.deepStrictEqual(
    [...document.querySelectorAll('#card .near.lit')].map((n: any) => n.dataset.id).sort(),
    ['consumer:SettingsVms', 'page:console', 'page:console'],
  );
  assert.ok(!document.querySelector('#card [data-id="consumer:ListConnector"]').classList.contains('lit'));
  assert.strictEqual(document.querySelectorAll('#card .strand.lit').length, 3, 'and the lines to them');

  // Chosen, it leaves only those; Escape brings the rest back.
  click(window, item('field:layout.details'));
  assert.deepStrictEqual(beside(document), {
    'Changed by': ['page:console'],
    'Read by': ['page:console', 'consumer:SettingsVms'],
  });
  assert.deepStrictEqual(crumbs(document), ['layout', 'details']);
  assert.strictEqual(says(document), 'details: written by setDetails; read by console and SettingsVms');
  document.dispatchEvent(new window.KeyboardEvent('keydown', { key: 'Escape' }));
  assert.strictEqual(beside(document)['Changed by'].length, 2);
  assert.deepStrictEqual(crumbs(document), ['layout']);
});

test('a neighbour says what it has to do with the row, and lights the things it uses', () => {
  const { window, document } = load(typical(), on('substate:session'));
  const near = document.querySelector('#card [data-id="page:logIn"]');
  assert.match(text(near), /screen · setToken, clearToken$/, 'one row, however many actions');
  hover(window, near);
  assert.strictEqual(says(document), 'logIn dispatches setToken and clearToken (onSubmit)');
  assert.strictEqual(document.querySelectorAll('#card .item.lit').length, 2);
});

test('a name in the sentence leads to what it names', () => {
  const { window, document } = load(loop(), on('substate:layout', 'action:layout.SetDetailsAction'));
  const link = [...document.querySelectorAll('#says button')].find((b: any) => b.textContent === 'SettingsVms');
  click(window, link);
  assert.strictEqual(middle(document), 'SettingsVms');
});

test('the source of what is spoken about opens in the editor', () => {
  const { window, document, host } = load(loop(), on('substate:layout', 'action:layout.SetDetailsAction'));
  click(window, document.getElementById('source'));
  assert.deepEqual(host.posted.at(-1), {
    type: 'open', file: '/repo/business/lib/redux/layout/actions/x.dart', line: undefined, column: undefined,
  });
});

test('a long name may break where its words meet, and is whole in the tooltip and when copied', () => {
  const name = 'SettingsAppearanceAndAccessibilityPreferencesConnector';
  const { document } = load(
    graphOf({
      nodes: [SUB('a', 'A', 'x'), CONSUMER(name)],
      edges: [edge(`consumer:${name}`, 'substate:a', 'reads', 'a.x')],
    }),
    on('substate:a'),
  );
  const near = document.querySelector('#card .near');
  assert.strictEqual(near.querySelector('.name').textContent, name, 'nothing is added to it');
  assert.strictEqual(near.querySelectorAll('.name wbr').length, 5);
  assert.strictEqual(near.title, name);
});

test('a long list is cut to a screenful, and opens whole', () => {
  const many = Array.from({ length: 24 }, (_, i) => `R${i}Connector`);
  const { window, document } = load(
    graphOf({
      nodes: [SUB('a', 'A', 'x'), ...many.map(CONSUMER)],
      edges: many.map((name) => edge(`consumer:${name}`, 'substate:a', 'reads', 'a.x')),
    }),
    on('substate:a'),
  );
  const shown = () => document.querySelectorAll('#card .near').length;
  assert.strictEqual(shown(), 8);
  const more = document.querySelector('#card .more');
  assert.strictEqual(more.textContent, 'Show all 24');
  click(window, more);
  assert.strictEqual(shown(), 24);
  assert.strictEqual(document.querySelector('#card .more').textContent, 'Show fewer');
});

/** What the search offers for `query`, as `title|note`. */
function search(window: any, document: any, query: string): string[] {
  const input = document.getElementById('find');
  input.value = query;
  input.dispatchEvent(new window.Event('input'));
  return [...document.querySelectorAll('#found [role=option]')].map(
    (o: any) => `${o.querySelector('.name').textContent}|${o.querySelector('.note').textContent}`,
  );
}

test('the search finds rows and what is on them, by a part or the first letters, and Enter goes there', () => {
  const { window, document } = load(loop());
  assert.deepStrictEqual(search(window, document, 'det'), ['details|field · layout', 'setDetails|action · layout']);
  assert.deepStrictEqual(search(window, document, 'sd'), ['setDetails|action · layout'], 'by its humps');
  assert.deepStrictEqual(search(window, document, 'SetDetailsAction'), ['setDetails|action · layout'], 'by its class');
  assert.deepStrictEqual(search(window, document, 'zzz'), []);
  assert.match(text(document.getElementById('found')), /Nothing by that name/);

  search(window, document, 'det');
  const input = document.getElementById('find');
  const press = (key: string) => input.dispatchEvent(new window.KeyboardEvent('keydown', { key, bubbles: true }));
  press('ArrowDown');
  assert.strictEqual(document.querySelector('#found [aria-selected=true] .name').textContent, 'setDetails');
  press('Enter');
  assert.strictEqual(middle(document), 'layout');
  assert.deepStrictEqual(crumbs(document), ['console', 'layout', 'setDetails']);
  assert.ok(document.getElementById('found').hidden);
});

const ROUTES = {
  pages: [
    { page: 'splash', path: '/splash', initial: true },
    { page: 'logIn', path: '/login', public: true },
    { page: 'registration', path: '/register', public: true },
  ],
  edges: [
    { from: 'logIn', to: 'registration', method: 'push', via: 'onPressedRegister' },
    { from: 'registration', to: 'logIn', method: 'pop', via: 'onPressedRegister', condition: 'status.isOk' },
  ],
};

test('Ctrl+F and / go to the search', () => {
  for (const init of [{ key: 'f', ctrlKey: true }, { key: '/' }]) {
    const { window, document } = load(typical());
    document.dispatchEvent(new window.KeyboardEvent('keydown', init));
    assert.strictEqual(document.activeElement?.id, 'find', init.key);
  }
});

test('Navigation asks for the hops, draws the screens in columns and the ones nothing joins apart', () => {
  const { window, document, host } = load(typical());
  click(window, document.querySelector('[data-tab=navigation]'));
  assert.deepEqual(host.posted, [{ type: 'routes' }]);
  assert.match(text(document.getElementById('navigation')), /Reading/);
  send(window, { type: 'routes', routes: ROUTES });
  const names = (sel: string) => [...document.querySelectorAll(sel)].map((s: any) => s.dataset.page);
  assert.deepStrictEqual(names('.layer:nth-child(1) .stop'), ['logIn']);
  assert.deepStrictEqual(names('.layer:nth-child(2) .stop'), ['registration'], 'the way back does not pull it in front');
  assert.deepStrictEqual(names('.loose .stop'), ['splash']);
  assert.strictEqual(document.querySelectorAll('.hop.back').length, 1);
  hover(window, document.querySelector('[data-page=registration]'));
  assert.strictEqual(
    says(document),
    'registration: goes back to logIn (onPressedRegister, when status.isOk); opened from logIn (onPressedRegister)',
  );
  click(window, document.querySelector('[data-page=registration]'));
  assert.strictEqual(host.state.tab, 'navigation', 'a click stands on it, here');
  assert.deepStrictEqual(crumbs(document), ['logIn', 'registration']);
});

test('Navigation of an app of one screen explains nothing it does not have', () => {
  const { window, document } = load(typical());
  click(window, document.querySelector('[data-tab=navigation]'));
  send(window, { type: 'routes', routes: { ...ROUTES, pages: ROUTES.pages.slice(0, 1), edges: [] } });
  const shown = document.getElementById('navigation');
  assert.match(text(shown), /^Screens ?1/);
  assert.strictEqual(shown.querySelector('.hint'), null);
  hover(window, shown.querySelector('.stop'));
  assert.match(says(document), /^\w+: frx found no hop to it or from it$/);
});

test('Navigation that cannot be read says so', () => {
  const { window, document } = load(typical());
  click(window, document.querySelector('[data-tab=navigation]'));
  send(window, { type: 'routes', routes: null });
  assert.match(text(document.getElementById('navigation')), /could not read the screens/);
});

test('Flow tells one screen step by step, and an action in it leads to its card', () => {
  const { window, document, host } = load(typical());
  click(window, document.querySelector('[data-tab=flow]'));
  assert.deepEqual(host.posted, [{ type: 'flow', page: 'logIn' }]);
  send(window, {
    type: 'flow',
    page: 'logIn',
    flow: {
      page: 'logIn',
      useCases: [
        {
          label: 'onSubmit',
          owner: 'FormConnector',
          steps: [
            { kind: 'dispatch', target: 'LogInAction', awaited: true, trigger: 'a' },
            { kind: 'dispatch', target: 'LogInAction', awaited: true, trigger: 'b' },
          ],
        },
        { label: 'onBack', steps: [{ kind: 'dispatch', target: 'GoAction.pop', awaited: false }] },
      ],
      actions: {
        LogInAction: {
          class: 'LogInAction', mixins: ['WaitingAction'], isAsync: true, writes: 'logIn.email, logIn.password',
          dispatches: [{ kind: 'dispatch', target: 'SetTokenAction', awaited: false, condition: 'ok' }],
          throwsUserException: false, file: '/repo/business/lib/redux/logIn/actions/x.dart',
        },
      },
      untraced: [{ connectorClass: 'FormConnector', count: 2 }],
    },
  });
  const flow = document.getElementById('flow');
  assert.deepStrictEqual([...flow.querySelectorAll('.trigger')].map((t: any) => t.textContent), ['onSubmit', 'onBack']);
  assert.strictEqual(flow.querySelector('h2').firstChild.textContent, 'Form', 'the region says which part of the screen');
  const step = flow.querySelector('.step');
  assert.match(text(step), /logIn ?waited for · async · WaitingAction ?writes logIn.email, logIn.password/);
  assert.match(text(step), /when ok ?setToken/);
  assert.strictEqual(flow.querySelectorAll('.case')[0].querySelectorAll(':scope > .steps > .step').length, 1, 'once');
  assert.match(text(flow), /goes back to the screen before/);
  assert.match(text(flow), /could not tie to anything a user does: 2 in FormConnector/);
  click(window, step.querySelector('button.name'));
  assert.strictEqual(host.state.tab, 'state');
  assert.deepStrictEqual(crumbs(document), ['logIn', 'logIn', 'logIn'], 'the screen, its slice, the action');
});

test('Flow on a slice offers the screens, those related to it first', () => {
  const { window, document } = load(typical(), on('substate:session'));
  click(window, document.querySelector('[data-tab=flow]'));
  const offered = [...document.querySelectorAll('#flow .stop')].map((s: any) => s.querySelector('.name').textContent);
  assert.deepStrictEqual(offered, ['logIn', 'registration']);
  assert.match(text(document.querySelector('#flow .stop')), /related to session/);
});

test('*All* draws one wire per pair of rows, state-changing ones last', () => {
  const { document } = load(typical(), EVERY);
  assert.deepStrictEqual(
    rows(document).sort(),
    ['page:logIn', 'page:registration', 'substate:logIn', 'substate:session'],
    'actions and selectors are rows of nobody — they fold into their substate',
  );
  const drawn = wires(document);
  assert.strictEqual(drawn.length, 3, 'logIn↔session, logIn↔logIn(state), logIn↔registration');
  const classes = drawn.map((w) => w.getAttribute('class'));
  // A line that dispatches among other things is a changing line, and every
  // changing line comes after every line that only reads or navigates.
  const changing = classes.map((c) => c.includes(' changes'));
  const firstChanging = changing.indexOf(true);
  assert.ok(firstChanging >= 0, 'something changes state');
  assert.ok(changing.slice(firstChanging).every(Boolean), `changing lines are drawn last: ${classes}`);
  assert.ok(classes.some((c) => c.includes('navigates') && !c.includes(' changes')));
});

test('hovering a row lights it, its wires and the rows across, and says it; leaving lets go', () => {
  const { window, document } = load(typical(), EVERY);
  const board = document.getElementById('board');
  hover(window, document.querySelector('.node[data-id="substate:session"]'));
  assert.ok(board.classList.contains('focusing'));
  assert.deepStrictEqual(
    [...document.querySelectorAll('.node.lit')].map((n: any) => n.dataset.id).sort(),
    ['page:logIn', 'substate:session'],
  );
  assert.strictEqual(document.querySelectorAll('path.wire.lit').length, 1);
  assert.strictEqual(says(document), 'session: changed by logIn');
  board.dispatchEvent(new window.Event('pointerleave'));
  assert.ok(!board.classList.contains('focusing'));
  assert.strictEqual(document.querySelectorAll('.lit').length, 0);
});

test('a click on a row of *All* stands on it', () => {
  const { window, document, host } = load(typical(), EVERY);
  click(window, document.querySelector('.node[data-id="substate:session"] .t'));
  assert.strictEqual(host.state.all, false);
  assert.strictEqual(middle(document), 'session');
  assert.ok(document.getElementById('every').hidden);
});

test("expanding a substate lists what it owns, and a redraw keeps the picture's wires and the focus", () => {
  // Expanding a row rebuilds every wire, and the pointer never leaves the row
  // while you do it — so without re-applying it the focused row's own relations
  // go dim along with everything else.
  const { window, document } = load(typical(), EVERY);
  const session = document.querySelector('.node[data-id="substate:session"]');
  const list = session.querySelector('.owned ul');
  assert.ok(list.hidden, 'folded to a count at first');
  assert.match(session.querySelector('.count').textContent, /2 actions/);
  hover(window, session);
  click(window, session.querySelector('.count'));
  assert.ok(!list.hidden);
  assert.deepStrictEqual([...list.querySelectorAll('li')].map((li: any) => li.textContent), ['setToken', 'clearToken']);
  assert.strictEqual(wires(document).length, 3, 'redrawn, not lost');
  assert.ok(session.classList.contains('lit'), 'the row under the pointer is still lit');
  assert.strictEqual(document.querySelectorAll('path.wire.lit').length, 1, 'and so is its wire, rebuilt');
  document.dispatchEvent(new window.Event('visibilitychange'));
  assert.ok(session.classList.contains('lit'), 'a visible page keeps its focus');
});

test('a row with many regions starts folded, and their lines land on it', () => {
  const { window, document, host } = load(
    graphOf({
      nodes: [PAGE('home', '/home'), CONSUMER('R1'), CONSUMER('R2'), CONSUMER('R3'), CONSUMER('R4'), SUB('a', 'A')],
      edges: [
        ...['R1', 'R2', 'R3', 'R4'].map((r) => edge('page:home', `consumer:${r}`, 'builds')),
        edge('consumer:R1', 'substate:a', 'uses'),
      ],
    }),
    EVERY,
  );
  const home = document.querySelector('.node[data-id="page:home"]');
  assert.ok(home.classList.contains('folded'), 'four regions is past the fold');
  assert.strictEqual(wires(document).length, 1, 'the region\'s line lands on the folded page');
  click(window, home.querySelector('.regions'));
  assert.ok(!home.classList.contains('folded'));
  // `deepEqual`, not strict: the value crossed from the page's realm, whose
  // Array is not this one's.
  assert.deepEqual(host.state.folded, [], 'the unfold is remembered');
  assert.strictEqual(wires(document).length, 1, 'the region now carries its own line');
});

test('what a row builds is beside it on its card, though *All* says it by nesting', () => {
  const { document } = load(
    graphOf({
      nodes: [PAGE('home', '/home'), CONSUMER('R1')],
      edges: [edge('page:home', 'consumer:R1', 'builds')],
    }),
    on('page:home'),
  );
  assert.deepStrictEqual(beside(document), { Builds: ['consumer:R1'] });
});

test('a same-column line is a curve out into its own margin, not a chord', () => {
  // An edge joining two nodes of one column has no business crossing the
  // middle: drawn straight it leaves one row's right edge and enters a
  // neighbour's left edge in the same column, looping across everything
  // between. No layout here, so every rect is zero and the curve is flat —
  // but it is still a curve, and still on its side.
  const { document } = load(
    graphOf({
      nodes: [PAGE('logIn', '/login'), PAGE('home', '/home')],
      edges: [edge('page:logIn', 'page:home', 'navigates', 'onDone')],
    }),
    EVERY,
  );
  const [wire] = wires(document);
  assert.match(wire.getAttribute('d'), /^M [\d.-]+ [\d.-]+ C /, 'a cubic, not a chord');
  assert.match(wire.getAttribute('class'), /navigates/);
  assert.strictEqual(document.querySelectorAll('#wires line').length, 0, 'no straight chords remain');
});

test('the gaps are grouped by reason, one line per edge', () => {
  const { document } = load(
    graphOf({
      nodes: [SUB('a', 'A')],
      unresolved: [
        { kind: 'dispatch-target', expr: 'One()', at: '/repo/a.dart', why: 'no file declares it', owner: 'x' },
        { kind: 'dispatch-target', expr: 'Two()', at: '/repo/b.dart', why: 'no file declares it', owner: 'x' },
        { kind: 'pop-destination', expr: 'pop()', at: '/repo/c.dart', why: 'the stack is not static', owner: 'x' },
      ],
    }),
    EVERY,
  );
  const box = document.querySelector('.gaps');
  assert.match(box.querySelector('h2').textContent, /3 unresolved/);
  assert.deepStrictEqual(
    [...box.querySelectorAll('.why')].map((p: any) => p.textContent),
    ['no file declares it', 'the stack is not static'],
  );
  const gaps = [...box.querySelectorAll('.gap')];
  assert.strictEqual(gaps.length, 3);
  assert.match(gaps[0].querySelector('code').textContent, /One\(\)/);
  assert.strictEqual(gaps[0].querySelector('.at').textContent, 'a.dart', 'relative to the root');
});

test('the refresh button asks the editor for a fresh picture, and for what the view was read from', () => {
  const { window, document, host } = load(typical());
  document.getElementById('refresh').dispatchEvent(new window.MouseEvent('click'));
  assert.deepEqual(host.posted, [{ type: 'refresh' }]);
  click(window, document.querySelector('[data-tab=navigation]'));
  document.getElementById('refresh').dispatchEvent(new window.MouseEvent('click'));
  assert.deepEqual(host.posted.slice(1), [{ type: 'routes' }, { type: 'refresh' }, { type: 'routes' }]);
});

/** The editor posting [graph]'s picture to the page as it stands. */
function post(window: any, graph: AppGraph): void {
  const { crossings: _crossings, ...drawable } = picture(graph, '/repo');
  send(window, { type: 'picture', picture: drawable });
}

test('a newer picture is drawn in place: where the reader stands, the open lists and the folds stay', () => {
  // The page used to be reloaded for every change the editor saw, and each
  // reload folded every list back to its count.
  const { window, document } = load(typical(), EVERY);
  click(window, document.querySelector('.node[data-id="substate:session"] .count'));

  const next = typical();
  next.nodes.push(SUB('cart', 'CartState'));
  post(window, next);

  assert.ok(rows(document).includes('substate:cart'), 'the new row is drawn');
  assert.strictEqual(rows(document).filter((id) => id === 'substate:session').length, 1, 'once');
  const session = document.querySelector('.node[data-id="substate:session"]');
  assert.ok(!session.querySelector('.owned ul').hidden, 'its list is still open');
  assert.strictEqual(wires(document).length, 3);

  click(window, session.querySelector('.t'));
  post(window, typical());
  assert.strictEqual(middle(document), 'session', 'and the reader still stands on it');
});

test('a row the newer picture no longer has is no longer on the way', () => {
  const { window, document } = load(typical(), { trail: [{ row: 'page:logIn' }, { row: 'substate:session' }] });
  assert.strictEqual(middle(document), 'session');
  const next = typical();
  next.nodes = next.nodes.filter((n) => n.id !== 'substate:session' && n.substate !== 'session');
  next.edges = next.edges.filter((e) => !e.to.includes('session'));
  post(window, next);
  assert.strictEqual(middle(document), 'logIn');
});

test('an app with nothing in it says so', () => {
  const { document } = load(graphOf({}));
  assert.match(text(document.getElementById('card')), /Nothing to show yet/);
});

test('a row seen unfolded stays unfolded; one new with many regions starts folded', () => {
  const regions = (page: string) => ['R1', 'R2', 'R3', 'R4'].map((r) => CONSUMER(`${page}${r}`));
  const builds = (page: string) =>
    ['R1', 'R2', 'R3', 'R4'].map((r) => edge(`page:${page}`, `consumer:${page}${r}`, 'builds'));
  const first = graphOf({ nodes: [PAGE('home', '/home'), ...regions('home')], edges: builds('home') });
  const { window, document } = load(first, EVERY);
  click(window, document.querySelector('.node[data-id="page:home"] .regions'));

  post(window, graphOf({
    nodes: [...first.nodes, PAGE('shop', '/shop'), ...regions('shop')],
    edges: [...first.edges, ...builds('shop')],
  }));
  assert.ok(!document.querySelector('.node[data-id="page:home"]').classList.contains('folded'), 'the reader’s choice');
  assert.ok(document.querySelector('.node[data-id="page:shop"]').classList.contains('folded'), 'a new row’s default');
});

test('a newer picture replaces the gaps rather than adding to them', () => {
  const gappy = graphOf({
    nodes: [SUB('a', 'A')],
    unresolved: [{ kind: 'dispatch-target', expr: 'One()', at: '/repo/a.dart', why: 'no file declares it', owner: 'x' }],
  });
  const { window, document } = load(gappy, EVERY);
  post(window, gappy);
  assert.strictEqual(document.querySelectorAll('#gaps .gap').length, 1);
  post(window, graphOf({ nodes: [SUB('a', 'A')] }));
  assert.strictEqual(document.querySelectorAll('#gaps .gap').length, 0);
});

test('the editor can ask for a row, and for a view; a row not there is ignored', () => {
  const { window, document, host } = load(typical(), EVERY);
  send(window, { type: 'show', id: 'substate:session' });
  assert.strictEqual(middle(document), 'session');
  assert.ok(!document.getElementById('card').hidden, 'out of *All*, where one row is lost');
  send(window, { type: 'show', id: 'substate:gone' });
  assert.strictEqual(middle(document), 'session');
  send(window, { type: 'show', tab: 'flow', id: 'page:logIn' });
  assert.strictEqual(host.state.tab, 'flow');
  assert.deepEqual(host.posted, [{ type: 'flow', page: 'logIn' }]);
});
