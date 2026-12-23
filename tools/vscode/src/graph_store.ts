// The app's graph for one project session: read once per change, and shared by
// everything that asks what the app contains — the tree, the Map, and the
// pickers that offer a substate or a page.
//
// `frx graph --json` answers all of them — it carries the rows `list-substates`
// and `list-routes` print, whole — so one read per change, held here, is what
// they share, and whoever draws from it redraws when it changes. Asked
// separately, each change would cost a read for the tree, another for the Map,
// and two list reads per picker.
import * as vscode from 'vscode';

import * as frx from './frx';
import * as resolve from './resolve';
import * as queries from './queries';
import type { AppGraph } from './queries';

export class GraphStore implements vscode.Disposable {
  /** The newest read, in flight or settled; null until the first. */
  private _read: Promise<AppGraph | null> | null = null;
  private _latest: AppGraph | null | undefined;
  /** Whether the newest read has landed empty-handed — see [current]. */
  private _failed = false;
  /** What keeps an unchanged graph the same object — see `queries.graph`. */
  private readonly _memo: queries.GraphMemo = {};
  private readonly _changed = new vscode.EventEmitter<AppGraph | null>();

  /**
   * Fired as each read lands with something new — the newest read's only, so an
   * older one that comes back late never replaces what a newer one said. A
   * graph equal to [latest] is not announced: nothing drawn from it would
   * change. Null when frx could not be read.
   */
  readonly onDidChange = this._changed.event;

  /**
   * @param root the session's project, fixed for its life (see `session.ts`)
   * @param _signal the session's: aborted when it closes, which stops a read
   */
  constructor(
    private readonly _context: vscode.ExtensionContext,
    readonly root: string,
    private readonly _signal?: AbortSignal,
  ) {}

  /**
   * What the newest read to land said, without waiting for one in flight;
   * undefined until the first has landed.
   */
  get latest(): AppGraph | null | undefined {
    return this._latest;
  }

  /**
   * The newest read — reading now if nothing has yet, or if the newest one
   * failed. Never rejects.
   *
   * A failure is not an answer worth keeping. It is what a window opened with
   * a wrong `frx.path`, or before the CLI was installed, reads first; kept, it
   * was what the Map and every picker got for the rest of the session however
   * the cause was fixed, since nothing on disk changes to refresh it. A read
   * still in flight is waited for rather than doubled, failing or not.
   */
  current(): Promise<AppGraph | null> {
    return this._read && !this._failed ? this._read : this.refresh();
  }

  /** Whether [read] is still the newest — no read has started since. */
  isNewest(read: Promise<AppGraph | null>): boolean {
    return this._read === read;
  }

  /**
   * Read the graph again. Settles with what it read, and tells whoever listens
   * once it has — unless a newer read has started meanwhile. Never rejects.
   */
  refresh(): Promise<AppGraph | null> {
    const read = this._load();
    this._read = read;
    this._failed = false;
    void read.then((graph) => {
      if (this._read !== read) return;
      this._failed = graph === null;
      if (graph !== null && graph === this._latest) return;
      this._latest = graph;
      this._changed.fire(graph);
    });
    return read;
  }

  dispose(): void {
    this._changed.dispose();
  }

  /**
   * One CLI read; null when there is no frx or the read failed. A throw would
   * otherwise be an unhandled rejection whenever nothing awaits the read — a
   * refresh with the tree collapsed and the Map shut — so it is written to the
   * output instead, which is where the "(frx unavailable — see FRX output)"
   * leaf sends the reader.
   */
  private async _load(): Promise<AppGraph | null> {
    try {
      const inv = await resolve.resolveFrx(this._context, this.root);
      return inv ? await queries.graph(inv, this.root, this._signal, this._memo) : null;
    } catch (err) {
      frx.output().appendLine(`FRX: the graph could not be read — ${err}`);
      return null;
    }
  }
}
