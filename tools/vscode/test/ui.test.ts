import { reset, stub, vscode } from './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import resolve = require('../src/resolve');
import project = require('../src/project');
import queries = require('../src/queries');
import ui = require('../src/ui');
import feedback = require('../src/feedback');
import type { AppGraph } from '../src/queries';

/** A graph holding [nodes], the rest empty — what the pickers read. */
function graphOf(nodes: any[]): AppGraph {
  return { nodes, edges: [], unresolved: [], orphans: [] };
}

const LOG_IN = { id: 'substate:logIn', kind: 'substate', name: 'logIn', type: 'LogInState', file: '/x' };
/** async_redux's own slice: in AppState, with no folder of ours. */
const WAIT = { id: 'substate:wait', kind: 'substate', name: 'wait', type: 'Wait' };
const page = (name: string, path: string) => ({ id: `page:${name}`, kind: 'page', name, route: 'XRoute', path });

test('pickSubstate: builds items, drops file-less wait, returns picked field', async () => {
  reset();
  vscode._quickPick = (items: any[]) => items[0];
  const s = await ui.pickSubstate(graphOf([LOG_IN, WAIT]), 'T');
  assert.deepStrictEqual(vscode._lastQuickPick!.items, [{ label: 'logIn', description: 'LogInState' }]);
  assert.strictEqual(vscode._lastQuickPick!.opts.matchOnDescription, true);
  assert.strictEqual(s, 'logIn');
});

test('pickSubstate: falls back to a free-text box when there is nothing to list', async () => {
  for (const graph of [graphOf([WAIT]), null]) {
    reset();
    vscode._input = 'typedName';
    const s = await ui.pickSubstate(graph, 'T');
    assert.strictEqual(vscode._lastQuickPick, null); // never offered a quick pick
    assert.strictEqual(s, 'typedName');
  }
});

test('pickSubstate: returns undefined when cancelled', async () => {
  reset();
  vscode._quickPick = undefined; // Esc
  assert.strictEqual(await ui.pickSubstate(graphOf([LOG_IN]), 'T'), undefined);
});

test('pickArtifact: groups substates/pages with separators, returns { name, kind }', async () => {
  reset();
  vscode._quickPick = (items: any[]) => items[3]; // the logIn page row (after both separators)
  const a = await ui.pickArtifact(graphOf([LOG_IN, page('logIn', '/login'), page('splash', '/splash')]), 'T');

  assert.deepStrictEqual(vscode._lastQuickPick!.items, [
    { label: 'Substates', kind: -1 },
    { label: 'logIn', description: 'LogInState', frxKind: 'substate' },
    { label: 'Pages', kind: -1 },
    { label: 'logIn', description: '/login', frxKind: 'page' },
    { label: 'splash', description: '/splash', frxKind: 'page' },
  ]);
  // The artifact kind must NOT ride on `kind` — that's the reserved separator prop.
  assert.deepStrictEqual(a, { name: 'logIn', kind: 'page' });
});

test('pickArtifact: omits a group that has no rows', async () => {
  reset();
  vscode._quickPick = (items: any[]) => items[1];
  await ui.pickArtifact(graphOf([LOG_IN]), 'T');
  assert.deepStrictEqual(
    vscode._lastQuickPick!.items.map((i: any) => i.label),
    ['Substates', 'logIn'],
  );
});

test('pickArtifact: free-text fallback yields an unknown kind', async () => {
  reset();
  vscode._input = 'typedName';
  assert.deepStrictEqual(await ui.pickArtifact(graphOf([]), 'T'), { name: 'typedName', kind: undefined });
});

test('pickPage: an app with no pages says what that leaves the caller unable to do', async () => {
  reset();
  let warned = '';
  stub(vscode.window, 'showWarningMessage', async (m: string) => void (warned = m));
  assert.strictEqual(await ui.pickPage(graphOf([LOG_IN]), 'Navigate from', 'nothing to navigate between'), undefined);
  // It said "nothing to diagram" to `add-nav` as well.
  assert.strictEqual(warned, 'FRX: no routes found — nothing to navigate between.');
});

test('pickPage: the page nodes, by the name the CLI resolves', async () => {
  reset();
  vscode._quickPick = (items: any[]) => items[1];
  const picked = await ui.pickPage(graphOf([LOG_IN, page('logIn', '/login'), page('home', '')]), 'T', 'x');
  assert.deepStrictEqual(vscode._lastQuickPick!.items, [
    { label: 'logIn', description: '/login' },
    { label: 'home', description: 'XRoute' },
  ]);
  assert.strictEqual(picked, 'home');
});

/** Lets the event loop turn, the way a pause between two clicks does. */
const tick = () => new Promise((r) => setImmediate(r));

/** Scripted `frx list-mixins --json`, in the shape the CLI emits. */
function stubMixins(): void {
  stub(queries, 'listMixins', async () => [
    { name: 'checkInternet', clause: 'CheckInternet', summary: 'connectivity', implies: null,
      conflictsWith: ['abortWhenNoInternet'] },
    { name: 'noDialog', clause: 'NoDialog', summary: 'no dialog', implies: 'checkInternet',
      conflictsWith: ['abortWhenNoInternet'] },
    { name: 'abortWhenNoInternet', clause: 'AbortWhenNoInternet', summary: 'abort', implies: null,
      conflictsWith: ['checkInternet', 'noDialog'] },
    { name: 'retry', clause: 'Retry', summary: 'retry', implies: null,
      conflictsWith: ['debounce'] },
    { name: 'debounce', clause: 'Debounce', summary: 'debounce', implies: null,
      conflictsWith: ['retry'] },
  ]);
}

test('pickMixins: ticking one of a conflicting pair unticks the other', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'retry' }];
    await tick();
    qp.selectedItems = [{ label: 'retry' }, { label: 'debounce' }];
    await tick();
    qp.accept();
  };
  const picked = await ui.pickMixins({} as any, '/r', 'T');
  // async_redux makes the pair a compile error; keeping both would scaffold a
  // file that cannot build.
  assert.deepStrictEqual(picked, ['debounce']);
  assert.match(vscode._lastCreatedQuickPick.placeholder, /Unticked retry/);
  assert.match(vscode._lastCreatedQuickPick.placeholder, /debounce/);
});

test('pickMixins: the list itself never changes', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'debounce' }];
    await tick();
    qp.accept();
  };
  await ui.pickMixins({} as any, '/r', 'T');
  // Removing rows was the first design: assigning `items` clears the selection
  // and reports it a tick later, wiping the pick that caused the rebuild.
  const offered = vscode._lastCreatedQuickPick.items.map((i: any) => i.label);
  assert.strictEqual(offered.length, 5);
  assert.ok(offered.includes('retry'), 'the excluded one is still shown');
});

test('pickMixins: compatible picks all survive', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'checkInternet' }];
    await tick();
    qp.selectedItems = [{ label: 'checkInternet' }, { label: 'retry' }];
    await tick();
    qp.accept();
  };
  const picked = await ui.pickMixins({} as any, '/r', 'T');
  assert.deepStrictEqual(picked!.sort(), ['checkInternet', 'retry']);
});

test('pickMixins: unticking by hand is respected', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'debounce' }];
    await tick();
    qp.selectedItems = [];
    await tick();
    qp.accept();
  };
  assert.deepStrictEqual(await ui.pickMixins({} as any, '/r', 'T'), []);
});

test('pickMixins: a set reached again by hand is a click, not an echo', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'retry' }];
    await tick();
    qp.selectedItems = [{ label: 'retry' }, { label: 'debounce' }]; // retry unticked
    await tick();
    qp.selectedItems = [];
    await tick();
    qp.selectedItems = [{ label: 'debounce' }]; // the same set as the write-back
    await tick();
    qp.accept();
  };
  // Left uncleared, the echo guard swallows this tick: the box shows it
  // checked and Enter yields nothing.
  assert.deepStrictEqual(await ui.pickMixins({} as any, '/r', 'T'), ['debounce']);
});

test('pickMixins: a conflicting pair arriving at once does not survive', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'retry' }, { label: 'debounce' }];
    await tick();
    qp.accept();
  };
  const picked = await ui.pickMixins({} as any, '/r', 'T');
  // Both are new, so a rule phrased over what *changed* never fires — and the
  // CLI then refuses the pair the picker exists to prevent.
  assert.deepStrictEqual(picked, ['debounce']);
});

test('pickMixins: an unreadable catalogue is reported, not passed off as none', async () => {
  reset();
  stub(queries, 'listMixins', async () => null);
  let warned = '';
  stub(vscode.window, 'showWarningMessage', async (m: string) => ((warned = m), undefined));
  assert.deepStrictEqual(await ui.pickMixins({} as any, '/r', 'T'), []);
  // A `list-mixins` that refused `--root` looked exactly like skipping the
  // step; the only trace was in the output channel.
  assert.match(warned, /could not read the action mixins/);
});

test('pickMixins: an implication is shown, not hidden', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = (qp: any) => qp.accept();
  await ui.pickMixins({} as any, '/r', 'T');
  const noDialog = vscode._lastCreatedQuickPick.items.find((i: any) => i.label === 'noDialog');
  assert.match(noDialog.description, /implies checkInternet/);
});

test('pickMixins: dismissing is not the same as picking none', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = (qp: any) => qp.hide();
  assert.strictEqual(await ui.pickMixins({} as any, '/r', 'T'), undefined);
});


test('pickMixins: a pick survives the pause before the next click', async () => {
  reset();
  stubMixins();
  vscode._driveQuickPick = async (qp: any) => {
    qp.selectedItems = [{ label: 'debounce' }];
    // Rebuilding `items` clears the selection and reports it on a later tick.
    // Accepting in the same turn hid that; a user pausing between clicks does
    // not, and saw the tick vanish the instant they made it.
    await tick();
    await tick();
    qp.accept();
  };
  const picked = await ui.pickMixins({} as any, '/r', 'T');
  assert.deepStrictEqual(picked, ['debounce']);
});

test('resolveOrExplain: comes back null without waiting for the notification to be answered', async () => {
  reset();
  // The CI runner: no binary anywhere and no dart to `dart run` with.
  stub(resolve, 'resolveFrx', async () => null);
  // A notification that offers buttons stays up until someone answers it, and
  // the promise behind it stays pending for as long as it does. Modelled as
  // never resolving, which is what a host with nobody at the keyboard is.
  stub(vscode.window, 'showErrorMessage', () => new Promise(() => {}));
  let timer: NodeJS.Timeout | undefined;
  try {
    const outcome = await Promise.race([
      project.resolveOrExplain({} as any, '/r'),
      new Promise((resolve) => (timer = setTimeout(() => resolve('still waiting'), 200))),
    ]);
    // Every command's promise held open until a click was how the integration
    // test's `frx.doctor` ran out its 60s on a runner that has neither.
    assert.strictEqual(outcome, null);
  } finally {
    clearTimeout(timer);
  }
});

test('reasonLines: a usage error is its reason, not the usage block after it', () => {
  // A rename refused as ambiguous said only 'Run "frx help" to see global options.'
  const stderr = [
    '"registration" is both a substate and a page. Disambiguate with --kind substate|page.',
    '',
    'Usage: frx rename <old> <new> [arguments]',
    '-h, --help    Print this usage information.',
    '    --kind    Which artifact to rename.',
    '',
    'Run "frx help" to see global options.',
    '',
  ].join('\n');
  assert.deepStrictEqual(feedback.reasonLines({ code: 64, stdout: '', stderr }), [
    '"registration" is both a substate and a page. Disambiguate with --kind substate|page.',
  ]);
});

test('reasonLines: any other failure keeps its lines, last the most telling', () => {
  const stderr = '  applying…\n✗ Substate "cart" not found.\n';
  assert.deepStrictEqual(feedback.reasonLines({ code: 70, stdout: '', stderr }), ['applying…', '✗ Substate "cart" not found.']);
  assert.deepStrictEqual(feedback.reasonLines({ code: 70, stdout: 'only stdout\n', stderr: '' }), ['only stdout']);
  assert.deepStrictEqual(feedback.reasonLines({ code: 1, stdout: '', stderr: '' }), []);
});

const KINDS = [{ label: 'sync' }, { label: 'async' }];
const ask = (more?: { label: string }[], name?: string) =>
  ui.askNameAndKind({ title: 'Add Action', placeHolder: 'fetchProfile', kinds: KINDS, more, name });

test('askNameAndKind: a name and Enter answer both questions', async () => {
  vscode._driveQuickPick = (qp: any) => {
    qp.value = '  fetchProfile ';
    qp.selectedItems = [qp.items[0]];
    qp.accept();
  };
  const asked = await ask();
  assert.deepStrictEqual([asked?.name, asked?.row.label], ['fetchProfile', 'sync'], 'the first kind is the default');
  assert.ok(
    vscode._lastCreatedQuickPick.items.every((r: any) => r.alwaysShow),
    'what is typed is the name, not a filter over the kinds',
  );
});

test('askNameAndKind: a name that cannot be used keeps the window, and says why', async () => {
  const shown: string[][] = [];
  vscode._driveQuickPick = (qp: any) => {
    const press = () => {
      qp.selectedItems = [qp.items[0]];
      qp.accept();
      shown.push(qp.items.map((r: any) => r.label));
    };
    press(); // nothing typed yet
    qp.value = '--force';
    press();
    qp.value = 'fetchProfile';
    press();
  };
  assert.strictEqual((await ask())?.name, 'fetchProfile');
  assert.deepStrictEqual(shown[0], ['sync', 'async'], 'an empty name is not an answer');
  assert.strictEqual(shown[1].length, 1);
  assert.match(shown[1][0], /^\$\(error\) /);
  assert.deepStrictEqual(shown[2], ['sync', 'async'], 'and the kinds are back once the name is good');
});

test('askNameAndKind: a row that changes the question needs no name, and keeps what was typed', async () => {
  vscode._driveQuickPick = (qp: any) => {
    qp.selectedItems = [qp.items.at(-1)];
    qp.accept();
  };
  const asked = await ask([{ label: 'With mixins…' }], 'fetch');
  assert.deepStrictEqual([asked?.name, asked?.row.label], ['fetch', 'With mixins…']);
  vscode._driveQuickPick = (qp: any) => qp.hide();
  assert.strictEqual(await ask(), undefined, 'Escape cancels');
});
