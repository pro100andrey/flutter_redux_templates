// What the extension asks the user: the prompts, pickers and confirmations every
// command repeats. Command code composes these instead of re-writing the same
// input boxes. What it tells them afterwards is feedback.ts; which project and
// which frx a command acts with is project.ts. Knows nothing about the settings
// or the extension's mutable state (watch, tree).
import * as vscode from 'vscode';

import { KINDS, LAYOUT } from './generated/contract';
import type { Invocation } from './frx';
import * as queries from './queries';
import type { AppGraph, GraphNode } from './queries';

/**
 * The kinds `frx remove --kind` accepts, in its order.
 *
 * A second statement of the CLI's list, and the only one the extension keeps —
 * `--kind` is passed as a string, so nothing else would catch a value the CLI
 * stopped accepting. `extension_contract_test.dart` compares this array against
 * the command's own `allowed`, from the side that owns it.
 *
 * The first two are *wired* artifacts, resolved from what the project declares;
 * the rest are file sets resolved from disk. Only the first two can be picked
 * from a list, because only they are nodes of the graph the pickers read — the
 * rest are reached by name, which is why `remove` auto-detects the kind.
 */
export const ARTIFACT_KINDS = KINDS.remove;

/** Which kind of artifact a picked row refers to. */
export type ArtifactKind = (typeof ARTIFACT_KINDS)[number];

/** The two the pickers can enumerate. */
export type ListedKind = Extract<ArtifactKind, 'substate' | 'page'>;

/**
 * What `pickArtifact` resolved to; `kind` is undefined on the free-text path.
 *
 * [ListedKind], not [ArtifactKind]: this picker enumerates substates and pages,
 * so a caller that only handles those two — `rename` — stays type-checked
 * against being handed an action.
 */
export interface PickedArtifact {
  name: string;
  kind: ListedKind | undefined;
}

/**
 * A picker row. `frxKind` — not `kind` — carries the artifact kind: `kind` is a
 * reserved QuickPickItem property (that's how a separator row is marked), and
 * putting our own string there is exactly the bug the type system now rejects.
 */
interface PickRow extends vscode.QuickPickItem {
  frxKind?: ListedKind;
}

/**
 * Why a typed name for something to create cannot be used, or undefined.
 *
 * Every name typed into a prompt is handed to the CLI as a positional, so the
 * rule is also what keeps one from being read as an option: a name that
 * started with `-` was parsed as a flag — `-b` asked for a build — and the
 * command then complained about a missing name that had been typed.
 */
export function nameError(v: string, what = 'Name'): string | undefined {
  const t = v.trim();
  if (!t) return `${what} is required.`;
  return /^[A-Za-z][A-Za-z0-9 _-]*$/.test(t)
    ? undefined
    : 'Start with a letter; use only letters, digits, spaces, _ or -.';
}

/**
 * Why a typed reference to something that already exists cannot be used, or
 * undefined — the wider shape `remove` resolves: a class (`_Private`,
 * `SetValueAction`), a field (`profile.email`). Still never a leading `-`, for
 * the reason [nameError] gives.
 */
function referenceError(v: string): string | undefined {
  const t = v.trim();
  if (!t) return 'Name is required.';
  return /^[A-Za-z_$][\w$. -]*$/.test(t)
    ? undefined
    : 'Start with a letter or _; use only letters, digits, _, $, . or spaces.';
}

/** Prompt for a name with the shared validation. Returns the trimmed name, or undefined if cancelled. */
export async function askName(title: string, placeHolder: string): Promise<string | undefined> {
  const value = await vscode.window.showInputBox({
    title: `FRX — ${title}`,
    prompt: 'Name — any casing (myProfile, my_profile, MyProfile)',
    placeHolder,
    ignoreFocusOut: true,
    validateInput: (v) => nameError(v),
  });
  return value === undefined ? undefined : value.trim();
}

/** What [askNameAndKind] asks. */
export interface NameAndKind<K extends vscode.QuickPickItem> {
  title: string;
  /** An example name, shown while nothing is typed. */
  placeHolder: string;
  /** What Enter makes of the name — the first of them, unless another is chosen. */
  kinds: readonly K[];
  /** Rows that change the question instead of answering it, so they need no name. */
  more?: readonly K[];
  /** The name typed so far, when the question is asked again after one of [more]. */
  name?: string;
}

/**
 * A name and what to make under it, in one window: type, press Enter.
 *
 * Asked apart — a box for the name, then a list for the kind — the commonest
 * answer cost a window it added nothing to. The kinds stand under the name as
 * it is typed, so the first is one Enter away and another one arrow more.
 *
 * Returns the trimmed name and the row chosen, or undefined when cancelled. The
 * name is valid by [nameError] unless the row is one of [NameAndKind.more].
 */
export function askNameAndKind<K extends vscode.QuickPickItem>(
  ask: NameAndKind<K>,
): Promise<{ name: string; row: K } | undefined> {
  // Whatever is typed is the name, not a filter over the rows.
  const shown = (rows: readonly K[]): K[] => rows.map((r) => ({ ...r, alwaysShow: true }));
  const kinds = shown(ask.kinds);
  const more = shown(ask.more ?? []);
  const line = { label: '', kind: vscode.QuickPickItemKind.Separator } as K;
  const rows = more.length ? [...kinds, line, ...more] : kinds;

  return new Promise((resolve) => {
    const qp = vscode.window.createQuickPick<K>();
    qp.title = `FRX — ${ask.title}`;
    qp.placeholder = `Name, any casing — ${ask.placeHolder}`;
    qp.ignoreFocusOut = true;
    qp.items = rows;

    // A name that cannot be used says so in place of the rows it could make.
    // Assigned only when that changes: new items put the choice back on the
    // first row, and would do it on every letter.
    let refused: string | undefined;
    const check = (value: string): void => {
      const error = value.trim() ? nameError(value) : undefined;
      if (error === refused) return;
      refused = error;
      qp.items = error ? [{ label: `$(error) ${error}`, alwaysShow: true } as K] : rows;
    };
    qp.onDidChangeValue(check);

    let answer: { name: string; row: K } | undefined;
    qp.onDidAccept(() => {
      const row = qp.selectedItems[0];
      if (!row || refused !== undefined) return;
      const name = qp.value.trim();
      if (!name && !more.includes(row)) {
        qp.placeholder = `Type a name first — ${ask.placeHolder}`;
        return;
      }
      answer = { name, row };
      qp.hide();
    });
    qp.onDidHide(() => {
      qp.dispose();
      resolve(answer);
    });
    qp.value = ask.name ?? '';
    qp.show();
  });
}

/** The substates a picker offers: those with a folder, which excludes async_redux's `wait`. */
function substatesOf(graph: AppGraph | null): GraphNode[] {
  return graph?.nodes.filter((n) => n.kind === 'substate' && n.file) ?? [];
}

/** The pages a picker offers, by the name `remove`, `rename` and `add-nav` resolve. */
function pagesOf(graph: AppGraph | null): GraphNode[] {
  return graph?.nodes.filter((n) => n.kind === 'page') ?? [];
}

/**
 * Pick an EXISTING substate by name, with type-to-filter over the app's graph.
 * Each row shows the AppState field + its state type; `showQuickPick` filters
 * by both as you type. Falls back to a free-text input box when there is
 * nothing to list (frx unavailable / no substates) so nothing is lost. Returns
 * the chosen field (camelCase), the typed text, or undefined if cancelled.
 *
 * @param graph the app's, from the session that holds it (`App.graph`)
 */
export async function pickSubstate(
  graph: AppGraph | null,
  title: string,
): Promise<string | undefined> {
  const subs = substatesOf(graph);
  if (subs.length) {
    const pick = await vscode.window.showQuickPick(
      subs.map((s) => ({ label: s.name, description: s.type })),
      {
        title: `FRX — ${title}`,
        placeHolder: 'Type to filter substates',
        matchOnDescription: true,
        ignoreFocusOut: true,
      },
    );
    return pick === undefined ? undefined : pick.label;
  }
  const typed = await vscode.window.showInputBox({
    title: `FRX — ${title}`,
    prompt: 'Substate name (its folder under redux, any casing)',
    placeHolder: 'profile',
    ignoreFocusOut: true,
    validateInput: (v) => nameError(v, 'Substate'),
  });
  return typed?.trim();
}

/**
 * Pick an EXISTING artifact — a substate OR a page — with type-to-filter over
 * the app's graph, split into **Substates** and **Pages** groups so the two
 * kinds don't read as one flat list.
 *
 * Returns `{ name, kind }` — `kind` lets the caller pass `--kind`, so the CLI
 * never has to re-ask which one you meant. The free-text fallback (nothing to
 * list) returns `{ name, kind: undefined }`. Undefined if cancelled.
 */
export async function pickArtifact(
  graph: AppGraph | null,
  title: string,
): Promise<PickedArtifact | undefined> {
  const substates: PickRow[] = substatesOf(graph).map((s) => ({
    label: s.name,
    description: s.type,
    frxKind: 'substate',
  }));
  const pages: PickRow[] = pagesOf(graph).map((p) => ({
    label: p.name,
    description: p.path || p.route,
    frxKind: 'page',
  }));

  if (substates.length || pages.length) {
    const items: PickRow[] = [];
    if (substates.length) {
      items.push({ label: 'Substates', kind: vscode.QuickPickItemKind.Separator }, ...substates);
    }
    if (pages.length) {
      items.push({ label: 'Pages', kind: vscode.QuickPickItemKind.Separator }, ...pages);
    }
    const pick = await vscode.window.showQuickPick(items, {
      title: `FRX — ${title}`,
      placeHolder: 'Type to filter substates & pages',
      matchOnDescription: true,
      ignoreFocusOut: true,
    });
    return pick === undefined ? undefined : { name: pick.label, kind: pick.frxKind };
  }

  const typed = await vscode.window.showInputBox({
    title: `FRX — ${title}`,
    prompt: 'Substate or page name (any casing)',
    placeHolder: 'myProfile',
    ignoreFocusOut: true,
    validateInput: referenceError,
  });
  return typed === undefined ? undefined : { name: typed.trim(), kind: undefined };
}

/**
 * Pick an EXISTING page, with type-to-filter over the app's graph. Rows show
 * the page's name plus its route's path. Returns the name (the casing the CLI
 * resolves), or undefined if cancelled / nothing to pick.
 *
 * @param nothing what an app with no pages leaves the caller unable to do —
 *   `nothing to diagram` — since the Flow view and `add-nav` both ask
 */
export async function pickPage(
  graph: AppGraph | null,
  title: string,
  nothing: string,
): Promise<string | undefined> {
  const items = pagesOf(graph).map((p) => ({ label: p.name, description: p.path || p.route }));
  if (!items.length) {
    vscode.window.showWarningMessage(`FRX: no routes found — ${nothing}.`);
    return undefined;
  }
  const pick = await vscode.window.showQuickPick(items, {
    title: `FRX — ${title}`,
    placeHolder: 'Type to filter pages',
    matchOnDescription: true,
    ignoreFocusOut: true,
  });
  return pick === undefined ? undefined : pick.label;
}

/** A quick pick among [items], as every step of a command asks one. */
export function pickOne<T extends vscode.QuickPickItem>(
  title: string,
  placeHolder: string,
  items: readonly T[],
): Thenable<T | undefined> {
  return vscode.window.showQuickPick<T>(items, { title: `FRX — ${title}`, placeHolder, ignoreFocusOut: true });
}

/** What a comma-separated list of names asks, and how it refuses one — see [askList]. */
export interface ListPrompt {
  title: string;
  prompt: string;
  placeHolder: string;
  /** The fewest names accepted, and what to say for fewer. */
  min: number;
  tooFew: string;
  /** What one name is called: `Invalid <noun> "x".` */
  noun: string;
}

/** Prompt for comma-separated names. Returns them trimmed, or undefined if cancelled. */
export async function askList(ask: ListPrompt): Promise<string[] | undefined> {
  const split = (v: string): string[] => v.split(',').map((t) => t.trim()).filter(Boolean);
  const raw = await vscode.window.showInputBox({
    title: `FRX — ${ask.title}`,
    prompt: ask.prompt,
    placeHolder: ask.placeHolder,
    ignoreFocusOut: true,
    validateInput: (v) => {
      const items = split(v);
      if (items.length < ask.min) return ask.tooFew;
      const bad = items.find((t) => nameError(t) !== undefined);
      return bad ? `Invalid ${ask.noun} "${bad}".` : undefined;
    },
  });
  return raw === undefined ? undefined : split(raw);
}

export async function confirmOverwrite(message: string): Promise<boolean> {
  const pick = await vscode.window.showWarningMessage(message, { modal: true }, 'Overwrite');
  return pick === 'Overwrite';
}

/**
 * Pick the folder under `ui/lib/` a widget goes into — one already in use, or
 * a new one by typing its name.
 *
 * `showQuickPick` can't do this: it only ever returns one of its items, and
 * `--dir` is deliberately open (a name that doesn't exist creates the folder).
 * So this drives a `QuickPick` directly and, while the typed text matches no
 * existing folder, offers it as a row of its own.
 *
 * The kind's usual home is listed first, described as such. Falls back to a
 * plain input box when frx can't be read, so nothing is lost.
 */
export async function pickDir(
  inv: Invocation,
  root: string,
  kind: string,
): Promise<string | undefined> {
  const known = await queries.listWidgetDirs(inv, root);
  if (!known) {
    return vscode.window.showInputBox({
      title: 'FRX — widget folder',
      prompt: `Folder under ${LAYOUT.ui} to write into`,
      placeHolder: 'inputs',
      ignoreFocusOut: true,
      validateInput: dirError,
    });
  }

  const home = known.home[kind];
  // The conventional folder first, then the rest in the CLI's order.
  const ordered = [
    ...(home && known.dirs.includes(home) ? [home] : []),
    ...known.dirs.filter((d) => d !== home),
  ];
  const rows = ordered.map((d) => ({
    label: d,
    description: d === home ? `where a ${kind} usually goes` : undefined,
  }));

  return new Promise((resolve) => {
    const qp = vscode.window.createQuickPick();
    qp.title = 'FRX — widget folder';
    qp.placeholder = 'Pick a folder, or type a new name to create one';
    qp.ignoreFocusOut = true;
    qp.items = rows;

    // While the typed text names no existing folder, it becomes its own row —
    // the only way to accept a value a QuickPick has no item for.
    qp.onDidChangeValue((value) => {
      const typed = value.trim();
      qp.items =
        typed && !ordered.includes(typed) && !dirError(typed, known.dirs)
          ? [{ label: typed, description: '$(add) new folder' }, ...rows]
          : rows;
    });

    let picked: string | undefined;
    qp.onDidAccept(() => {
      picked = qp.selectedItems[0]?.label ?? qp.value.trim();
      qp.hide();
    });
    qp.onDidHide(() => {
      qp.dispose();
      resolve(picked && !dirError(picked, known.dirs) ? picked : undefined);
    });
    qp.show();
  });
}

/**
 * The CLI's `--dir` rule, checked here so the picker can reject as you type.
 *
 * `existing` matters: the CLI accepts a folder that is already there *as it is
 * named* and only enforces snake_case for one it has to create. Applying the
 * new-folder rule to everything made the picker stricter than the CLI — it
 * would list a `myWidgets` returned by `list-widget-dirs` and then refuse the
 * pick, silently, by resolving undefined. add_widget_command.dart says so at
 * the point it decides: "otherwise the editor's picker would offer names
 * (`myWidgets`) that this then refuses". A folder inside one that exists is
 * judged the same way: only the part that is new.
 */
function dirError(value: string, existing: readonly string[] = []): string | undefined {
  const v = value.trim();
  if (!v) return 'A folder is required.';
  if (existing.includes(v)) return undefined;
  // Sorted by the CLI, so the last one it starts with is the deepest.
  const parent = [...existing].reverse().find((d) => v.startsWith(`${d}/`));
  return /^[a-z][a-z0-9_]*(\/[a-z][a-z0-9_]*)*$/.test(parent ? v.slice(parent.length + 1) : v)
    ? undefined
    : 'Use a lower_snake_case folder name, or a path of them: reader/composites.';
}

/** Order-independent identity of a selection, for recognising an echo. */
const keyOf = (names: readonly string[]): string => [...names].sort().join(',');

/**
 * Multi-select over the action mixins, resolving conflicts as you pick.
 *
 * async_redux makes some pairs a compile error — it has them collide on a
 * private member — so a combination the CLI would refuse must not survive the
 * picker. Ticking one of a conflicting pair unticks the other, and the
 * placeholder says which went and why.
 *
 * **The list itself never changes.** Removing the conflicting rows was the
 * obvious design and it does not work: assigning `items` clears the selection
 * and reports that on a later tick, so the pick that triggered the rebuild is
 * wiped a moment after you make it. Unticking instead touches only
 * `selectedItems`, whose echo can be recognised and ignored — and it reads
 * better anyway, because you see what happened rather than watching a row
 * disappear.
 *
 * The rule is not re-encoded here: `conflictsWith` arrives from the CLI with
 * the implications already folded in, so this is set membership.
 *
 * Returns the chosen names, `[]` for none, or undefined when cancelled — the
 * three outcomes a caller has to tell apart.
 */
export async function pickMixins(
  inv: Invocation,
  root: string,
  title: string,
): Promise<string[] | undefined> {
  const all = await queries.listMixins(inv, root);
  if (!all) {
    // Not the same as "no mixins wanted": the catalogue is compiled into the
    // CLI, so an empty read means frx could not be run or is older than this
    // extension. Returning [] quietly is how a `list-mixins` that refused
    // `--root` looked exactly like a user skipping the step.
    vscode.window.showWarningMessage(
      'FRX: could not read the action mixins — scaffolding without them. ' +
        'See the FRX output; the CLI may be older than the extension.',
    );
    return [];
  }
  if (all.length === 0) return [];

  const excludes = new Map(all.map((m) => [m.name, new Set(m.conflictsWith)]));
  const items = all.map((m) => ({
    label: m.name,
    description: m.implies ? `${m.summary} · implies ${m.implies}` : m.summary,
  }));

  return new Promise((resolve) => {
    const qp = vscode.window.createQuickPick<(typeof items)[number]>();
    qp.title = title;
    qp.canSelectMany = true;
    qp.ignoreFocusOut = true;
    qp.items = items;
    qp.placeholder = 'Behaviour mixins — press Enter to skip';

    /// The exact set last written back, so its echo is not read as a click.
    /// Cleared once seen: a set reached again by hand is a real click, and
    /// treating it as another echo silently dropped the tick.
    let echo: string | null = null;
    let chosen: string[] = [];

    qp.onDidChangeSelection((picked) => {
      const names = picked.map((p) => p.label);
      if (keyOf(names) === echo) {
        echo = null;
        return;
      }

      // Resolved over the whole selection, newest first, rather than over what
      // changed: a pair arriving in one event is both-new, so a rule phrased as
      // "the newest pick evicts what it excludes" never fires and the pair
      // survives to be refused by the CLI.
      const kept: string[] = [];
      const dropped: string[] = [];
      const blame = new Map<string, string>();
      for (const name of [...names].reverse()) {
        const clash = kept.find((k) => excludes.get(name)?.has(k));
        if (clash === undefined) {
          kept.unshift(name);
        } else {
          dropped.unshift(name);
          blame.set(name, clash);
        }
      }
      chosen = kept;

      qp.placeholder = dropped.length === 0
        ? 'Behaviour mixins — press Enter to skip'
        : dropped
            .map((d) => `Unticked ${d} — async_redux excludes it with ${blame.get(d)}`)
            .join(' · ');

      if (dropped.length === 0) return;
      echo = keyOf(chosen);
      qp.selectedItems = items.filter((i) => chosen.includes(i.label));
    });

    // Accept records the answer and hides; hiding is the one place that
    // resolves and disposes, so a dismissal cannot leak a pending promise.
    let accepted: string[] | undefined;
    qp.onDidAccept(() => {
      accepted = [...chosen];
      qp.hide();
    });
    qp.onDidHide(() => {
      qp.dispose();
      resolve(accepted);
    });
    qp.show();
  });
}
