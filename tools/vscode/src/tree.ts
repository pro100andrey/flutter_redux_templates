// The FRX tree view: the app's substates and routes, read from the CLI's
// `frx graph --json`. A substate expands into what belongs to it — its actions
// and selectors — and clicking any row opens its source. The item context menu
// offers "Add action…" (substates) and "Remove" (substates and routes).
// Monorepo only.
//
// One `graph` read backs the whole tree rather than a `list-*` call per group:
// the graph carries the same rows plus the facts a flat list drops (what a
// substate owns, whether a route is `initial`/`public`, which actions nothing
// dispatches). The read is the session's `GraphStore`, shared with the Map and
// the pickers — VSCode calls getChildren once per group and again per expanded
// node, and that is one process either way.
import * as fs from 'fs';
import * as vscode from 'vscode';

import { pushInto } from './collections';
import type { NodeKind } from './generated/contract';
import type { GraphStore } from './graph_store';
import type { AppGraph, GraphNode } from './queries';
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
  /** Set on the two top-level rows; identifies which list to expand. */
  groupKind?: 'substates' | 'routes';
  /** The artifact's base name, in the casing the CLI resolves. */
  frxName?: string;
  frxKind?: ArtifactKind;
  /**
   * The project the row is of — the session's. What an inline action acts
   * on, rather than whichever project the active editor's file is in.
   */
  frxRoot?: string;
  /** Set on a substate row: the id whose children are its actions/selectors. */
  substateOf?: string;
}

/**
 * A graph as read, with the two lookups every row asks computed once.
 *
 * The rows used to ask the graph directly — every substate row scanned all
 * the nodes to learn whether anything was under it, and every expansion
 * scanned them again for what, and rebuilt the orphan map. Small graphs never
 * noticed; the shape was quadratic in the nodes all the same.
 */
interface Read {
  graph: AppGraph;
  /** A substate's actions and selectors, in the graph's order, by its name. */
  owned: Map<string, GraphNode[]>;
  /** Why frx found nothing reaching a node, by node id. */
  why: Map<string, string>;
}

function read(graph: AppGraph): Read {
  return { graph, owned: ownedBySubstate(graph), why: orphanReasons(graph) };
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
    return element;
  }

  async getChildren(element?: FrxTreeItem): Promise<FrxTreeItem[]> {
    if (!element) {
      return [
        this._group('Substates', 'substates', 'database'),
        this._group('Routes', 'routes', 'browser'),
      ];
    }

    const read = await this._read();
    if (!read) return [leaf('(frx unavailable — see FRX output)', 'warning')];
    const { graph, owned, why } = read;

    if (element.groupKind === 'substates') {
      return this._rows(
        graph.nodes.filter((n) => n.kind === 'substate'),
        (n) => this._substateItem(n, owned.has(n.name)),
      );
    }
    if (element.groupKind === 'routes') {
      return this._rows(
        graph.nodes.filter((n) => n.kind === 'page'),
        (n) => this._routeItem(n),
      );
    }
    if (element.substateOf) {
      const substate = graph.nodes.find((n) => n.id === `substate:${element.substateOf}`);
      const rows = (owned.get(element.substateOf) ?? []).map((n) =>
        n.kind === 'action'
          ? this._actionItem(n, why.has(n.id))
          : this._selectorItem(n, why.get(n.id)),
      );
      // The slice's own fields after what acts on it: a fifty-field slice
      // would otherwise push every action off the screen. Each carries the
      // graph's verdict on it — `field:setup.agentErrorOn  written, nothing
      // reads it` — the one thing about a field the source cannot say.
      for (const f of substate?.fields ?? []) {
        rows.push(this._fieldItem(substate!, f, why.get(`field:${substate!.name}.${f}`)));
      }
      return rows.length === 0 ? [leaf('(none)', 'info')] : rows;
    }
    return [];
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

  /** Map rows to items, or a single "(none)" leaf when there are none. */
  private _rows(nodes: GraphNode[], make: (n: GraphNode) => FrxTreeItem): FrxTreeItem[] {
    if (nodes.length === 0) return [leaf('(none)', 'info')];
    return nodes.map(make);
  }


  private _group(
    label: string,
    groupKind: 'substates' | 'routes',
    icon: string,
  ): FrxTreeItem {
    const item = new FrxTreeItem(label, vscode.TreeItemCollapsibleState.Expanded);
    item.groupKind = groupKind;
    item.contextValue = 'frxGroup';
    item.iconPath = new vscode.ThemeIcon(icon);
    return item;
  }

  /** @param owns whether anything is under it — see `Read.owned` */
  private _substateItem(n: GraphNode, owns: boolean): FrxTreeItem {
    // Collapsible only when something is actually under it — an expand arrow
    // that opens onto "(none)" is a promise the row cannot keep. async_redux's
    // `wait` field owns nothing of ours, lists no fields, and stays a leaf.
    const expands = owns || (n.fields?.length ?? 0) > 0;
    const item = new FrxTreeItem(
      n.name,
      expands
        ? vscode.TreeItemCollapsibleState.Collapsed
        : vscode.TreeItemCollapsibleState.None,
    );
    item.description = n.type ?? '';
    item.contextValue = 'frxSubstate';
    item.frxName = n.name;
    item.frxKind = 'substate';
    item.frxRoot = this._store.root;
    item.substateOf = expands ? n.name : undefined;
    item.iconPath = new vscode.ThemeIcon('symbol-field');
    this._openOn(item, n);
    return item;
  }

  /** One field of a substate, marked when the graph found no reader of it. */
  private _fieldItem(substate: GraphNode, field: string, dead?: string): FrxTreeItem {
    const item = new FrxTreeItem(field, vscode.TreeItemCollapsibleState.None);
    item.description = dead ?? '';
    item.contextValue = 'frxField';
    item.frxName = field;
    item.frxKind = 'field';
    item.frxRoot = this._store.root;
    item.iconPath = new vscode.ThemeIcon(dead ? 'warning' : 'symbol-variable');
    // The state file: every field of the slice is declared in it.
    this._openOn(item, { file: substate.file });
    return item;
  }

  private _routeItem(n: GraphNode): FrxTreeItem {
    const item = new FrxTreeItem(n.route ?? n.name, vscode.TreeItemCollapsibleState.None);
    item.description = routeDescription(n);
    item.contextValue = 'frxRoute';
    // The page's own name, which `remove` and `rename` resolve — not its route class.
    item.frxName = n.name;
    item.frxKind = 'page';
    item.frxRoot = this._store.root;
    item.iconPath = new vscode.ThemeIcon('browser');
    this._openOn(item, n);
    return item;
  }

  private _actionItem(n: GraphNode, orphan: boolean): FrxTreeItem {
    const item = new FrxTreeItem(actionLabel(n), vscode.TreeItemCollapsibleState.None);
    item.description = actionDescription(n, orphan);
    item.contextValue = 'frxAction';
    // A warning icon, not a squiggle: an action with no dispatcher found is a fact
    // worth seeing, not a defect (the dispatcher may be the code you are about
    // to write), which is why `doctor` stays quiet about it.
    item.iconPath = new vscode.ThemeIcon(orphan ? 'warning' : 'zap');
    this._openOn(item, n);
    return item;
  }

  private _selectorItem(n: GraphNode, unused?: string): FrxTreeItem {
    // `SelectLogIn.isWaiting` → `isWaiting`: under its own substate the prefix
    // is the row above.
    const dot = n.name.lastIndexOf('.');
    const item = new FrxTreeItem(
      dot >= 0 ? n.name.slice(dot + 1) : n.name,
      vscode.TreeItemCollapsibleState.None,
    );
    item.description = unused ?? '';
    item.contextValue = 'frxSelector';
    // Same treatment as an unreached action, for the same reason: in a template
    // an unread selector can be API offered to whoever builds on it, so it is
    // shown rather than reported.
    item.iconPath = new vscode.ThemeIcon(unused ? 'warning' : 'symbol-property');
    this._openOn(item, n);
    return item;
  }

  /**
   * Wire a click-to-open on [item] for the node's source.
   *
   * Jumps to the declaration when the node says where it is: every selector in
   * the app shares one `selectors.dart`, so opening the file alone lands you at
   * the top and leaves you to find the getter yourself.
   */
  private _openOn(item: FrxTreeItem, n: Pick<GraphNode, 'file' | 'line' | 'column'>): void {
    if (!n.file || !fs.existsSync(n.file)) return;
    const uri = vscode.Uri.file(n.file);
    item.resourceUri = uri;
    item.command = {
      command: 'vscode.open',
      title: 'Open',
      arguments: [uri, selectionAt(n)],
    };
  }
}

/**
 * `vscode.open` options that put the cursor on the declaration, or undefined
 * when the node names no position (the file *is* the artifact — an action, a
 * page connector — and its top is the right landing).
 *
 * frx counts lines and columns from 1, the way an editor shows them; the API
 * counts from 0.
 */
export function selectionAt(
  n: Pick<GraphNode, 'line' | 'column'>,
): vscode.TextDocumentShowOptions | undefined {
  if (!n.line) return undefined;
  const at = new vscode.Position(n.line - 1, Math.max(0, (n.column ?? 1) - 1));
  return { selection: new vscode.Range(at, at) };
}

/**
 * What an action row is titled: the name, with whatever its id carries past
 * the substate. A private step is `InstallSkillsAction._AgentWorking`, because
 * two files in one substate can each declare an `_AgentWorking`, and two rows
 * titled alike under one substate read as one artifact listed twice. The Map
 * titles its rows by the same rule.
 */
export function actionLabel(n: GraphNode): string {
  const prefix = `action:${n.substate ?? ''}.`;
  return n.substate && n.id.startsWith(prefix) ? n.id.slice(prefix.length) : n.name;
}

/**
 * The node kinds a substate owns — the one statement of it. The tree lists
 * them under the substate's row, and the map folds them into it (`picture`
 * draws an edge into one as an edge into the substate); the two used to each
 * spell the rule out, and a kind added to one alone either went unlisted or
 * threw on the page.
 */
export const OWNED_KINDS: ReadonlySet<NodeKind> = new Set(['action', 'selector']);

/**
 * Each substate's actions and selectors, in the graph's order, by the
 * substate's name.
 */
export function ownedBySubstate(graph: AppGraph): Map<string, GraphNode[]> {
  const owned = new Map<string, GraphNode[]>();
  for (const n of graph.nodes) {
    if (OWNED_KINDS.has(n.kind) && n.substate) pushInto(owned, n.substate, n);
  }
  return owned;
}

/**
 * The ids frx found nothing reaching, mapped to why, for per-row lookup —
 * actions and selectors the graph found no use of.
 */
function orphanReasons(graph: AppGraph): Map<string, string> {
  return new Map(graph.orphans.map((o) => [o.node, o.why]));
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

function leaf(label: string, icon: string): FrxTreeItem {
  const item = new FrxTreeItem(label, vscode.TreeItemCollapsibleState.None);
  item.iconPath = new vscode.ThemeIcon(icon);
  return item;
}
