// The "create & wire" commands for what takes more than a name: substate, page,
// navigation, action, field, selector and tabs. Each takes the shared `app`
// context, asks its questions and hands the answers to the scaffold engine.
// The single-file scaffolders and `add-package` are scaffolders.ts. Activation
// just registers these; the FRX overlay delegates to them.
import * as vscode from 'vscode';

import { KINDS, LAYOUT, type Kind } from '../generated/contract';

import type { App } from '../app';
import { substateOfActiveFile } from '../cursor';
import * as project from '../project';
import { create } from '../scaffold';
import * as ui from '../ui';

/**
 * The `--kind` pickers: values from the CLI, prose from here.
 *
 * The values were hand-copied — four sets of them, and only `remove --kind` had
 * a test, so three could drift silently and the fourth was caught by a regex
 * over this file's text. Now `KINDS` is generated from each command's own
 * ArgParser and the blurbs are a `Record` over it: add a kind in Dart, run
 * `xtask contract`, and this stops compiling until somebody writes what it does.
 * The order is the CLI's, so the picker lists them the way `--help` does.
 */
const SUBSTATE_BLURBS: Record<Kind<'substate'>, string> = {
  value: 'Single nullable `value` field + SetValueAction',
  search: '`query` string + `IList<int> view` + SetQueryAction',
  table: 'byId `IMap` table + view + Add… / Retrieve… actions',
};

const ACTION_BLURBS: Record<Kind<'action'>, string> = {
  sync: 'AppState? reduce()',
  async: 'Future<AppState?> reduce() async',
  waiting: 'extends Action with WaitingAction',
};

const NAV_BLURBS: Record<Kind<'nav'>, string> = {
  push: 'Keep the current screen underneath (default)',
  replace: 'Swap the current screen for the destination',
  navigate: 'Go there, reusing the route if it is already up',
};

/** A quick-pick row per value, in the CLI's own order. */
function picks<K extends string>(
  values: readonly K[],
  blurbs: Record<K, string>,
): vscode.QuickPickItem[] {
  return values.map((label) => ({ label, description: blurbs[label] }));
}


/**
 * Add a substate. `root` is the project of the tree row it was asked from, for
 * this and every command below — not the active editor's project.
 */
export async function addSubstate(app: App, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;

  const asked = await ui.askNameAndKind({
    title: 'Add Substate',
    placeHolder: 'myProfile',
    kinds: picks(KINDS.substate, SUBSTATE_BLURBS),
  });
  if (!asked) return;
  const { name, row: kind } = asked;

  await create({
    app,
    target,
    args: ['add-substate', name, '--kind', kind.label],
    title: `FRX: creating ${name}…`,
    overwrite: { prompt: `Substate "${name}" already exists. Overwrite its files?`, subject: name },
    // The state model is the substate file you edit next.
    open: LAYOUT.stateSuffix,
    did: `created substate "${name}"`,
  });
}

export async function addPage(app: App, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;

  const asked = await ui.askNameAndKind({
    title: 'Add Page',
    placeHolder: 'myProfile',
    kinds: [
      { label: 'Protected', description: 'Requires a session' },
      { label: 'Public', description: 'Reachable while logged out — added to the auth guard' },
    ],
  });
  if (!asked) return;
  const { name, row: access } = asked;

  await create({
    app,
    target,
    args: ['add-page', name, ...(access.label === 'Public' ? ['--public'] : [])],
    title: `FRX: creating page ${name}…`,
    overwrite: { prompt: `Page "${name}" already exists. Overwrite its files?`, subject: `page ${name}` },
    // The page (ui) is the dumb widget you flesh out first; open it.
    open: LAYOUT.pageSuffix,
    did: `created page "${name}"`,
  });
}

/**
 * Wire a navigation hop: page A gains a callback that pushes page B, and B's
 * route parameters come along.
 *
 * Both pages must already be registered — `add-nav` refuses an unregistered
 * destination because auto_route generates no route class to push — so both
 * sides are picked from the app's graph rather than typed. `page` (from a
 * screen's tree row) skips the first.
 */
export async function addNav(app: App, page?: string, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;
  const graph = await app.graph(target);
  const from = page ?? (await ui.pickPage(graph, 'Navigate from', 'nothing to navigate between'));
  if (from === undefined) return;
  const to = await ui.pickPage(graph, `Navigate from "${from}" to`, 'nothing to navigate to');
  if (to === undefined) return;
  if (from === to) {
    vscode.window.showWarningMessage('FRX: a page cannot navigate to itself.');
    return;
  }

  const kind = await ui.pickOne(`${from} → ${to}`, 'Which GoAction', picks(KINDS.nav, NAV_BLURBS));
  if (kind === undefined) return;

  // add-nav edits existing files and is idempotent — it reports "already has"
  // and stops — so there is no overwrite to prompt for.
  const written = await create({
    app,
    target,
    args: ['add-nav', from, to, '--kind', kind.label],
    title: `FRX: wiring ${from} → ${to}…`,
  });
  if (!written) return;
  vscode.window.showInformationMessage(
    `FRX: ${from} → ${to} wired. Hook the callback to whatever the user taps.`,
  );
}

/** The kind of action last made here, offered first the next time. */
const LAST_ACTION_KIND = 'frx.lastActionKind';

const ANOTHER_SUBSTATE = '$(database) Another substate…';
const WITH_MIXINS = '$(extensions) With mixins…';

/**
 * Add a ReduxAction into a substate, in one window: its name, and the kind it
 * is — the one made last time first, so the usual action is a name and Enter.
 *
 * The substate is the one asked about: `presetState`, from a tree row or a
 * lens; the one whose file is being edited; and only failing both, picked. It
 * is in the title, with a row under the kinds to change it. The async_redux
 * mixins are such a row too — most actions take none, and a step for them was
 * paid by every action.
 */
export async function addAction(app: App, presetState?: string, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;
  const { inv, targetDir } = target;

  const graph = await app.graph(target);
  const pickState = () => ui.pickSubstate(graph, 'Action — substate');
  let state = presetState ?? substateOfActiveFile(graph, targetDir) ?? (await pickState());
  if (state === undefined) return;

  const last = app.context.workspaceState.get<string>(LAST_ACTION_KIND);
  const kinds = picks(KINDS.action, ACTION_BLURBS)
    .map((k) => (k.label === last ? { ...k, description: `${k.description} · last used` } : k))
    .sort((a, b) => Number(b.label === last) - Number(a.label === last));

  let name = '';
  let mixins: string[] = [];
  let kind: string | undefined;
  while (kind === undefined) {
    const asked = await ui.askNameAndKind({
      title: `Add Action to ${state}${mixins.length ? ` with ${mixins.join(', ')}` : ''}`,
      placeHolder: 'fetchProfile',
      name,
      kinds,
      more: [
        { label: ANOTHER_SUBSTATE, description: `now ${state}` },
        { label: WITH_MIXINS, description: mixins.join(', ') || 'retry, debounce, check internet and the like' },
      ],
    });
    if (!asked) return;
    name = asked.name;
    // Backing out of either list leaves the action as it was, and its window open.
    if (asked.row.label === ANOTHER_SUBSTATE) state = (await pickState()) ?? state;
    // Narrowed as you pick: the CLI owns the catalogue and the exclusion rule.
    else if (asked.row.label === WITH_MIXINS) mixins = (await ui.pickMixins(inv, targetDir, 'FRX — Mixins')) ?? mixins;
    else kind = asked.row.label;
  }
  await app.context.workspaceState.update(LAST_ACTION_KIND, kind);

  await create({
    app,
    target,
    args: [
      'add-action', name, '--state', state, '--kind', kind,
      ...mixins.flatMap((m) => ['--mixin', m]),
    ],
    title: `FRX: action ${name}…`,
    overwrite: { prompt: `Action "${name}" already exists. Overwrite?`, subject: name },
    open: '_action.dart',
    did: `created action ${name} in ${state}`,
  });
}

/** A "scaffold a setter action too?" row. */
interface SetterPick extends vscode.QuickPickItem {
  action: boolean;
}

/**
 * Add a field to an existing substate's freezed state (+ optional setter).
 * `presetState` (from the state-file lens) skips the substate prompt; `root`
 * as for [addAction].
 */
export async function addField(app: App, presetState?: string, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;

  let state = presetState;
  if (!state) {
    state = await ui.pickSubstate(await app.graph(target), 'Add field — substate');
    if (state === undefined) return;
  }

  const spec = await vscode.window.showInputBox({
    title: `FRX — Field for "${state}"`,
    prompt: 'name:type — e.g. email:String?, count:int, tags:IList<String>',
    placeHolder: 'email:String?',
    ignoreFocusOut: true,
    validateInput: (v) => {
      const t = v.trim();
      const i = t.indexOf(':');
      if (i <= 0 || i === t.length - 1) return 'Use name:type.';
      // A positional: a leading `-` would be read as an option (see ui.nameError).
      return /^[A-Za-z_]/.test(t) ? undefined : 'The field name starts with a letter.';
    },
  });
  if (spec === undefined) return;

  const base = ['add-field', state.trim(), spec.trim()];

  // A non-nullable type needs a @Default(<expr>) — a state is built with no args.
  const type = spec.trim().slice(spec.trim().indexOf(':') + 1).trim();
  if (!type.endsWith('?')) {
    const def = await vscode.window.showInputBox({
      title: `FRX — Default for "${type}"`,
      prompt: `A non-nullable field needs @Default(<expr>). Enter the expression (or cancel and make ${type} nullable).`,
      placeHolder: '0 / false / const []',
      ignoreFocusOut: true,
      validateInput: (v) => (v.trim() ? undefined : 'A default is required for a non-nullable type.'),
    });
    if (def === undefined) return;
    base.push('--default', def.trim());
  }

  const setter = await ui.pickOne<SetterPick>('Setter action', 'Scaffold a setter action too?', [
    { label: 'No setter', action: false },
    { label: 'Also create Set<Field>Action', action: true },
  ]);
  if (setter === undefined) return;
  if (setter.action) base.push('--action');

  // A new field breaks compilation until freezed regenerates — the build is
  // asked for the way every scaffolder's is, before the run.
  await create({
    app,
    target,
    args: base,
    title: `FRX: add field to ${state}…`,
    // The setter, when one was asked for; the state file is only edited.
    open: '_action.dart',
    did: `added field to "${state}"`,
  });
}

/** Add a computed getter to a substate's Select<Pascal> selector. `presetState` and `root` as for [addAction]. */
export async function addSelector(app: App, presetState?: string, root?: string): Promise<void> {
  const target = await project.resolveTarget(app.context, root);
  if (!target) return;

  const state = presetState ?? (await ui.pickSubstate(await app.graph(target), 'Add selector — substate'));
  if (state === undefined) return;

  const name = await ui.askName(`Add selector to "${state}"`, 'isValid');
  if (name === undefined) return;

  const type = await vscode.window.showInputBox({
    title: `FRX — Return type for "${name}"`,
    prompt: 'Getter return type (e.g. bool, String?, IList<int>)',
    value: 'Object?',
    ignoreFocusOut: true,
  });
  if (type === undefined) return;

  await create({
    app,
    target,
    args: ['add-selector', state.trim(), name, ...(type.trim() ? ['--type', type.trim()] : [])],
    title: `FRX: add selector to ${state}…`,
    did: `added selector "${name}" to ${state}`,
  });
}

/** Scaffold a tab flow: shell name + a comma-separated list of tab pages. */
export async function addTabs(app: App): Promise<void> {
  const target = await project.resolveTarget(app.context);
  if (!target) return;

  const name = await ui.askName('Add Tabs', 'dashboard');
  if (name === undefined) return;

  const tabs = await ui.askList({
    title: 'Tabs: tab pages',
    prompt: 'Comma-separated tab names (≥2), e.g. home, profile, settings',
    placeHolder: 'home, profile',
    min: 2,
    tooFew: 'Provide at least two tab names.',
    noun: 'tab name',
  });
  if (tabs === undefined) return;

  await create({
    app,
    target,
    args: ['add-tabs', name, ...tabs.flatMap((t) => ['--tab', t])],
    title: `FRX: tabs ${name}…`,
    overwrite: { prompt: `Some files for "${name}" already exist. Overwrite?`, subject: name },
    // The first tab page is the one to flesh out.
    open: LAYOUT.pageSuffix,
    did: `created tabs "${name}"`,
  });
}
