// Everything that is about one project — the `build_runner` watch, the tree,
// the audit, the code lenses, the F2 and quick-fix providers, the folder
// watchers and the refresh that ties them together — built for one root and
// torn down as a unit.
//
// **Why a unit.** These used to be created once, on the first folder set that
// held a project, each keeping the root it was built with. When the workspace
// folders changed, `paths.forgetWorkspaceRoot()` made the Map, the Flow view and
// the audit re-resolve, while the tree, the watch and the lenses stayed on the
// old one: the Problems panel audited one app beside a tree of another, and a
// watch kept building a project that was no longer open. So there is one answer
// to "which project" — `paths.findWorkspaceRoot()` — and one owner of what
// depends on it: when the answer changes, the session is replaced whole.
import * as vscode from 'vscode';

import { FrxCodeActionProvider } from './code_actions';
import * as codegen from './codegen_choice';
import { FrxLensProvider } from './codelens';
import { FrxDoctor } from './doctor';
import * as resolve from './resolve';
import { watchSources } from './source_watcher';
import { GraphStore } from './graph_store';
import { FrxHealth } from './health';
import { RefreshScheduler } from './refresh';
import { FrxRenameProvider } from './rename_provider';
import { FrxTreeProvider } from './tree';
import * as upgradeCheck from './upgrade_check';
import { FrxWatch } from './watch';

/** What a session is, as far as whoever holds it is concerned. */
export interface Session extends vscode.Disposable {
  readonly root: string;
}

/**
 * Keeps exactly one session, for the project the workspace currently has.
 *
 * Generic over the session so the replacement rule can be tested without
 * building a real one.
 */
export class SessionHost<S extends Session> implements vscode.Disposable {
  private _current: S | null = null;

  /**
   * @param _open builds the session for a root
   * @param _findRoot the one answer to "which project" — `paths.findWorkspaceRoot`
   */
  constructor(
    private readonly _open: (root: string) => S,
    private readonly _findRoot: () => string | null,
  ) {}

  /** The live session, or null when the workspace holds no project. */
  get current(): S | null {
    return this._current;
  }

  /**
   * Bring the session in line with the project the workspace has now: keep it
   * when the root is the same, and otherwise close it and open the new one (or
   * none).
   */
  sync(): S | null {
    const root = this._findRoot();
    if (this._current && this._current.root === root) return this._current;
    const old = this._current;
    this._current = null;
    old?.dispose();
    if (root) this._current = this._open(root);
    return this._current;
  }

  dispose(): void {
    this._current?.dispose();
    this._current = null;
  }
}

/** The per-project services, live for one root. */
export class ProjectSession implements Session {
  readonly watch: FrxWatch;
  readonly doctor: FrxDoctor;
  /** The app's graph, read once per change — the tree's, the Map's and the pickers'. */
  readonly graph: GraphStore;
  readonly tree: FrxTreeProvider;
  private readonly _refresh: RefreshScheduler;
  private readonly _disposables: vscode.Disposable[] = [];
  /**
   * Stops every read this session has in flight. Aborted by [dispose]: a closed
   * session's `frx graph` or `frx doctor` has nobody left to answer, and one
   * that hung would otherwise go on running after the window moved on.
   */
  private readonly _reads = new AbortController();

  constructor(
    context: vscode.ExtensionContext,
    readonly root: string,
  ) {
    const signal = this._reads.signal;
    this.graph = new GraphStore(context, root, signal);
    this.tree = new FrxTreeProvider(this.graph);
    this._refresh = new RefreshScheduler(() => Promise.all([this.graph.refresh(), this.doctor.refresh()]));
    this.doctor = new FrxDoctor(context, root, () => this.refresh(), signal);
    this.watch = new FrxWatch(context, root, resolve.resolveDart);
    this.watch.onBuilt = () => this._refresh.soon();
    const health = new FrxHealth(this.doctor, this.watch, () => codegen.codegenMode(context, root));
    const healthView = vscode.window.createTreeView('frx.health', { treeDataProvider: health });

    this._disposables.push(
      this._refresh,
      this.graph,
      this.watch,
      vscode.window.createTreeView('frx.tree', { treeDataProvider: this.tree, showCollapseAll: true }),
      healthView,
      health,
      // How many problems there are, on the panel's icon: seen with it shut.
      this.doctor.onDidChange(() => (healthView.badge = health.badge)),
      codegen.onDidChange(() => health.redraw()),
      ...this.doctor.disposables,
      vscode.languages.registerCodeLensProvider(
        { language: 'dart', scheme: 'file' },
        new FrxLensProvider(),
      ),
      // F2 on a substate/page symbol → rename the whole artifact via frx rename.
      vscode.languages.registerRenameProvider(
        { language: 'dart', scheme: 'file' },
        new FrxRenameProvider(context),
      ),
      // Quick-fix lightbulbs on auto-fixable `frx doctor` findings — on every
      // file kind it can anchor to, not just Dart (see FrxCodeActionProvider).
      vscode.languages.registerCodeActionsProvider(
        FrxCodeActionProvider.selector,
        new FrxCodeActionProvider(),
        FrxCodeActionProvider.metadata,
      ),
      ...watchSources(root, () => this._refresh.soon()),
      // A read that failed for want of a runnable frx is not retried by
      // anything on disk: pointing `frx.path` at the binary changes a setting,
      // not a source file. So the setting is watched too — the tree's
      // "(frx unavailable)" row and the audit come back without a ⟳.
      vscode.workspace.onDidChangeConfiguration((e) => {
        if (e.affectsConfiguration('frx.path')) void this.refresh();
        if (e.affectsConfiguration('frx.runBuildRunner')) health.redraw();
      }),
    );

    // Reap before resuming, and in that order: a watch left behind by a crashed
    // window still holds the build lock, so starting a second one would have it
    // ask the first to exit — which is the shape that produces two half-working
    // watches. `dispose()` never ran for that first one, and nothing else in the
    // extension can reach it.
    //
    // Only while the watch is on. A crash leaves the persisted toggle ON, so
    // that is when there can be a leftover of ours; off, the reap is a Dart VM
    // spent on every window, and `build_runner stop` would end a watch someone
    // runs in a terminal.
    const watch = this.watch;
    if (watch.enabled) void watch.reapStaleWatch().catch(() => {}).then(() => watch.resume());
    // The initial audit into the Problems panel, and the graph's first read —
    // here, so the rows are there when the section is opened rather than read
    // on the click (see FrxTreeProvider).
    void this.refresh();
    // Whether the CLI and this extension are the pair that shipped together,
    // and once a day whether a newer release exists. After the audit rather
    // than before it: the audit is what the window opened for, and this is
    // news that can arrive a moment later. The mismatch is said, not awaited —
    // it is worth a warning, never a wait.
    void resolve
      .resolveFrx(context, root)
      .then((inv) => {
        if (!inv) return;
        void upgradeCheck.noteCompatibility(context, inv);
        return upgradeCheck.maybeCheckForUpgrade(context, inv);
      })
      .catch(() => {});
  }

  /** Refresh the tree and the audit now — once more after, if one is running. */
  refresh(): Promise<void> {
    return this._refresh.now();
  }

  dispose(): void {
    this._reads.abort();
    for (const d of this._disposables.splice(0)) d.dispose();
  }
}
