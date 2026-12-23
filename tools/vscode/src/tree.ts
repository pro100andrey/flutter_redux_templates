// The App section of the FRX panel: the app's state and its screens, read from
// the CLI's `frx graph --json`.
//
// A slice expands into what belongs to it — its actions, its fields, its
// computed selectors — and a screen into where it leads and what it
// dispatches. Clicking a row opens its source. What a row offers beside that is
// the manifest's (`view/item/context`): creating is one click, on the group or
// the slice; renaming and removing are on the right button, where a stray click
// does not land.
//
// One `graph` read backs the whole tree rather than a `list-*` call per group:
// the graph carries the same rows plus the facts a flat list drops (what a
// slice owns, who reads a field, where a screen leads, which actions nothing
// dispatches). The read is the session's `GraphStore`, shared with the Map and
// the pickers.
import * as fs from 'fs';
import * as path from 'path';
import * as vscode from 'vscode';

import { selectionAt } from './feedback';
import { actionLabel, getterOf, ownedBySubstate, shortAction } from './graph_model';
import type { GraphStore } from './graph_store';
import type { AppGraph, GraphEdge, GraphNode } from './queries';
import type { ArtifactKind } from './ui';

/**
 * A tree row plus the extension's own metadata.
 *
 * Declared as a subclass rather than assigned onto a plain `vscode.TreeItem`:
 * the command handlers read `item.frxName` / `item.frxKind` off whatever the
 * context menu hands them, and a monkey-patched property is invisible to both
 * the compiler and the next reader.
 */
export class FrxTreeItem extends vscode.TreeItem {
  /** The artifact's base name, in the casing the CLI resolves. */
  frxName?: string;
  frxKind?: ArtifactKind;
  /** The graph's id for it — what the Map is asked to show. */
  frxId?: string;
  /**
   * The project the row is of — the session's. What an inline action acts
   * on, rather than whichever project the active editor's file is in.
   */
  frxRoot?: string;
  /**
   * The rows under it, made when it is expanded; absent on a leaf. Drawn from
   * the read the row itself was drawn from: a newer graph redraws the tree
   * from the top, so a row never outlives its read.
   */
  rows?: () => FrxTreeItem[];

  withIcon(id: string): this {
    this.iconPath = new vscode.ThemeIcon(id);
    return this;
  }

  /**
   * Say which file the row is, so the editor marks it as it marks that file in
   * the Explorer: changed, new, has errors. Not for a row that shares its file —
   * a field, a selector — or one edit would mark every one of them.
   */
  of(file: string | null | undefined): this {
    if (file) this.resourceUri = vscode.Uri.file(file);
    return this;
  }

  /**
   * Put [size] rows under this one. None leaves it a leaf: an expand arrow
   * that opens onto nothing is a promise the row cannot keep.
   */
  over(size: number, rows: () => FrxTreeItem[]): this {
    if (size === 0) return this;
    this.collapsibleState = vscode.TreeItemCollapsibleState.Collapsed;
    this.rows = rows;
    return this;
  }
}

/** A graph as read, with the lookups the rows ask computed once. */
interface Read {
  graph: AppGraph;
  byId: Map<string, GraphNode>;
  /** A slice's actions and selectors, in the graph's order, by its name. */
  owned: Map<string, GraphNode[]>;
  /** Why frx found nothing reaching a node, by node id. */
  why: Map<string, string>;
  /** The relations that start at a node, and those that end at one, by its id. */
  from: Map<string, GraphEdge[]>;
  to: Map<string, GraphEdge[]>;
}

function read(graph: AppGraph): Read {
  return {
    graph,
    byId: new Map(graph.nodes.map((n) => [n.id, n])),
    owned: ownedBySubstate(graph),
    why: new Map(graph.orphans.map((o) => [o.node, o.why])),
    from: Map.groupBy(graph.edges, (e) => e.from),
    to: Map.groupBy(graph.edges, (e) => e.to),
  };
}

export class FrxTreeProvider implements vscode.TreeDataProvider<FrxTreeItem> {
  private readonly _emitter = new vscode.EventEmitter<FrxTreeItem | undefined>();

  /** Fired to make VSCode re-query the tree. */
  readonly onDidChangeTreeData = this._emitter.event;

  /** The lookups for the graph last drawn from, kept until the store moves on. */
  private _last: { graph: AppGraph; read: Read } | null = null;

  /**
   * @param _store the session's graph. The tree re-queries when it changes and
   *   never reads on its own: the session refreshes the store at every change
   *   rather than leaving the read to the next getChildren, because VSCode
   *   only asks a section that is visible and expanded — a section collapsed
   *   while the last change landed would read the whole graph on the click
   *   that opened it. Read at the change, the rows are there when the section is.
   */
  constructor(private readonly _store: GraphStore) {
    _store.onDidChange(() => this._emitter.fire(undefined));
  }

  getTreeItem(element: FrxTreeItem): vscode.TreeItem {
    // Else a screen reader reads the tooltip — the class and its path — and not
    // the row.
    const said = [element.label, element.description].filter(Boolean).join(', ');
    element.accessibilityInformation ??= { label: said };
    return element;
  }

  async getChildren(element?: FrxTreeItem): Promise<FrxTreeItem[]> {
    if (element) return element.rows?.() ?? [];
    const now = await this._read();
    if (!now) return [new FrxTreeItem('(frx unavailable — see FRX output)').withIcon('warning')];
    const slices = now.graph.nodes.filter((n) => n.kind === 'substate' && !isFramework(n, now));
    const screens = now.graph.nodes.filter((n) => n.kind === 'page');
    return [
      this._group('State', 'frxState', 'database', slices, (n) => this._slice(n, now)),
      this._group('Screens', 'frxScreens', 'browser', screens, (n) => this._screen(n, now)),
    ];
  }

  /**
   * The store's newest graph, with its lookups — computed once per graph.
   *
   * What the newest read said once one has landed, failed or not, rather than
   * `current()`, which reads again after a failure. The store's own event is
   * what makes VSCode ask the tree again, so answering a failed read's event
   * with another read would answer that read's event with a third, for as long
   * as frx stays unreadable.
   */
  private async _read(): Promise<Read | null> {
    const graph = this._store.latest !== undefined ? this._store.latest : await this._store.current();
    if (!graph) return null;
    if (this._last?.graph !== graph) this._last = { graph, read: read(graph) };
    return this._last.read;
  }

  /** One of the two top rows: how many it holds, and them under it. */
  private _group(
    label: string,
    context: 'frxState' | 'frxScreens',
    icon: string,
    nodes: GraphNode[],
    make: (n: GraphNode) => FrxTreeItem,
  ): FrxTreeItem {
    const item = new FrxTreeItem(label, vscode.TreeItemCollapsibleState.Expanded).withIcon(icon);
    item.description = `${nodes.length}`;
    item.contextValue = context;
    item.frxRoot = this._store.root;
    item.rows = () => (nodes.length ? nodes.map(make) : [new FrxTreeItem('(none)').withIcon('info')]);
    return item;
  }

  /** A slice: its actions, then its fields, then what its selectors compute. */
  private _slice(n: GraphNode, now: Read): FrxTreeItem {
    const owned = now.owned.get(n.name) ?? [];
    const actions = owned.filter((o) => o.kind === 'action');
    const selectors = owned.filter((o) => o.kind === 'selector');
    const item = this._artifact(n, 'substate', 'frxSubstate', 'symbol-field');
    item.description = count(actions.length, 'action');
    item.tooltip = this._tooltip(n.type ?? n.name, n);
    // A field's selector hands it over under the same name, so the two are one
    // row: listed apart, every field of a slice stood in it twice. After the
    // actions, because a fifty-field slice would push them off the screen.
    const computed = new Map(selectors.map((s) => [getterOf(s), s]));
    const fields = (n.fields ?? []).map((field) => {
      const selector = computed.get(field);
      computed.delete(field);
      return { field, selector };
    });
    return item.over(actions.length + fields.length + computed.size, () => [
      ...actions.map((a) => this._action(a, now)),
      ...fields.map((f) => this._field(n, f.field, f.selector, now)),
      ...[...computed.values()].map((s) => this._selector(s, now)),
    ]);
  }

  /** A screen: the screens it opens, then the actions it dispatches. */
  private _screen(n: GraphNode, now: Read): FrxTreeItem {
    const out = now.from.get(n.id) ?? [];
    const opens = targets(out, 'navigates', now);
    const fires = targets(out, 'dispatches', now);
    // The page's own name is what `remove` and `rename` resolve — not its route class.
    const item = this._artifact(n, 'page', 'frxRoute', 'browser');
    item.description = routeDescription(n);
    item.tooltip = this._tooltip(n.route ?? n.name, n);
    return item.over(opens.length + fires.length, () => [
      ...opens.map((p) => this._row(p.name, 'arrow-right', p, p.route)),
      ...(fires.length ? [this._dispatched(fires)] : []),
    ]);
  }

  /**
   * What a screen dispatches, behind one row: a console's one page dispatches
   * seventy, and the line that matters at first is which slices they change.
   */
  private _dispatched(actions: GraphNode[]): FrxTreeItem {
    const item = new FrxTreeItem(count(actions.length, 'action')).withIcon('zap');
    item.description = [...new Set(actions.map((a) => a.substate))].join(', ');
    return item.over(actions.length, () =>
      actions.map((a) => {
        const row = this._row(shortAction(actionLabel(a)), 'zap', a);
        row.description = a.substate ?? '';
        return row;
      }),
    );
  }

  private _action(n: GraphNode, now: Read): FrxTreeItem {
    const orphan = now.why.has(n.id);
    // A warning icon, not a squiggle: an action with no dispatcher found is a fact
    // worth seeing, not a defect (the dispatcher may be the code you are about
    // to write), which is why `doctor` stays quiet about it.
    const item = this._row(shortAction(actionLabel(n)), orphan ? 'warning' : 'zap', n, actionLabel(n));
    item.description = actionDescription(n, orphan);
    item.contextValue = 'frxAction';
    return item.of(n.file);
  }

  /**
   * One field of a slice and who reads it — or the graph's verdict that nobody
   * does, `written, no reader found`: the one thing about a field its source
   * cannot say.
   */
  private _field(slice: GraphNode, field: string, selector: GraphNode | undefined, now: Read): FrxTreeItem {
    const unread = selector && now.why.get(selector.id);
    const dead = now.why.get(`field:${slice.name}.${field}`) ?? (unread && `its selector: ${unread}`);
    // The state file: every field of the slice is declared in it.
    const item = this._row(field, dead ? 'warning' : 'symbol-variable', { file: slice.file });
    item.description = dead ?? (selector ? readBy(selector, now) : '');
    item.contextValue = 'frxField';
    item.frxName = field;
    item.frxKind = 'field';
    item.frxRoot = this._store.root;
    return item;
  }

  /** A selector that is no field's own: what the slice computes. */
  private _selector(n: GraphNode, now: Read): FrxTreeItem {
    const unused = now.why.get(n.id);
    // Same treatment as an unreached action, for the same reason: in a template
    // an unread selector can be API offered to whoever builds on it, so it is
    // shown rather than reported.
    const item = this._row(getterOf(n), unused ? 'warning' : 'symbol-property', n, n.name);
    item.description = unused ?? readBy(n, now);
    item.contextValue = 'frxSelector';
    return item;
  }

  /** The row of an artifact the commands act on, and the Map can show. */
  private _artifact(n: GraphNode, kind: ArtifactKind, context: string, icon: string): FrxTreeItem {
    const item = this._row(n.name, icon, n);
    item.contextValue = context;
    item.frxName = n.name;
    item.frxKind = kind;
    item.frxId = n.id;
    item.frxRoot = this._store.root;
    return item.of(n.file);
  }

  /** A row that opens [at], and says what it is of when hovered: its [name], and the file. */
  private _row(
    label: string,
    icon: string,
    at: Pick<GraphNode, 'file' | 'line' | 'column'>,
    name = label,
  ): FrxTreeItem {
    const item = new FrxTreeItem(label).withIcon(icon);
    item.tooltip = this._tooltip(name, at);
    // Jumps to the declaration when the node says where it is: every selector in
    // the app shares one `selectors.dart`, so opening the file alone lands you at
    // the top and leaves you to find the getter yourself.
    if (at.file && fs.existsSync(at.file)) {
      item.command = {
        command: 'vscode.open',
        title: 'Open',
        arguments: [vscode.Uri.file(at.file), selectionAt(at)],
      };
    }
    return item;
  }

  private _tooltip(name: string, at: Pick<GraphNode, 'file'>): string {
    return at.file ? `${name}\n${path.relative(this._store.root, at.file)}` : name;
  }
}

/**
 * async_redux's own slice — `wait` — which the app composes but does not
 * write: frx has no file for it, and nothing of ours is under it.
 */
function isFramework(n: GraphNode, now: Read): boolean {
  return !n.file && !n.fields?.length && !now.owned.has(n.name);
}

/** The nodes [edges] of one kind lead to, each once, in the graph's order. */
function targets(edges: GraphEdge[], kind: GraphEdge['kind'], now: Read): GraphNode[] {
  const ids = new Set(edges.filter((e) => e.kind === kind).map((e) => e.to));
  return [...ids].flatMap((id) => now.byId.get(id) ?? []);
}

/** Who reads [selector]: by name while a row has room for the names, then how many. */
function readBy(selector: GraphNode, now: Read): string {
  const readers = (now.to.get(selector.id) ?? []).filter((e) => e.kind === 'uses');
  const names = new Set(
    readers.map((e) => {
      const n = now.byId.get(e.from);
      if (!n) return e.from;
      if (n.kind === 'action') return shortAction(actionLabel(n));
      return n.kind === 'selector' ? getterOf(n) : n.name;
    }),
  );
  if (names.size === 0) return '';
  return names.size <= 2 ? `read by ${[...names].join(', ')}` : `read by ${names.size}`;
}

/** `1 action`, `3 actions`, and nothing for none. */
function count(n: number, noun: string): string {
  return n === 0 ? '' : `${n} ${noun}${n === 1 ? '' : 's'}`;
}

/** A route row's grey text: its path, plus what makes it special. */
export function routeDescription(n: GraphNode): string {
  const tags = [n.path, n.initial ? 'initial' : null, n.public ? 'public' : null].filter(
    Boolean,
  );
  return tags.join(' · ');
}

/** An action row's grey text: how it runs, and whether anything reaches it. */
export function actionDescription(n: GraphNode, orphan: boolean): string {
  const tags = [
    n.isAsync ? 'async' : null,
    ...(n.mixins ?? []),
    n.throwsUserException ? 'throws' : null,
    orphan ? 'no dispatcher found' : null,
  ].filter(Boolean);
  return tags.join(' · ');
}
