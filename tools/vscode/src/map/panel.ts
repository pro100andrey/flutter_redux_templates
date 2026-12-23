// FRX Map — the app's structure, drawn from the wiring graph.
//
// Its purpose is **orientation**: arriving in unfamiliar code and seeing how the
// app is put together. It used to read two flat lists and draw two hub-and-spoke
// diagrams — strictly less than the tree already shows, in a heavier container.
// But the poverty was in the *data source*, not in the idea of a picture: one
// `frx graph --json` read carries substates, their actions and selectors,
// services, the persistor, consumer connectors and every edge between them, and
// that data had no visual form at all.
//
// **It stands on one row.** What a reader asks is about one thing — who changes
// this, who reads it, where does it lead — and a picture of every line in the app
// answers it only after the eye has followed one line out of forty. So the page
// opens on one slice or screen with what it touches on either side, and a click on
// a neighbour goes there. Where the screens lead and what can be done on one are
// views of the same page, on the same row, read from the CLI when first opened.
//
// **The whole app is still there, behind All,** and legible by a skeleton rather
// than a filter: substates and pages are always visible, actions and selectors are
// counts on their owner. The first grow slowly with an app and the second fast.
// What a screen builds is nested under it instead of joined to it by a wire: on a
// real console app that was one page and twenty-five such lines, a rope down the
// left margin.
//
// **Two surfaces, one stated division:**
//
//   The tree is an actionable inventory of what exists.
//   The picture is the relationships between what exists.
//
// So **hygiene marks are not shown here.** "Nothing dispatches this" describes an
// absence of relationships and belongs to the tree, which has a row to hang it
// on. **Unresolved edges are** shown: a diagram reads as exhaustive, so it owes
// the reader a statement of where its own edges are incomplete.
//
// No CLI change was needed to build this — the graph output already carries each
// action's and selector's owning substate, and each substate's state file.
//
// This is the panel: opening it, keeping it drawn and answering its page. The
// fold from graph to picture is picture.ts, the page's HTML html.ts, and the
// page itself src/page/.
import * as vscode from 'vscode';

import { selectionAt } from '../feedback';
import { showDiagram } from '../flow_view';
import * as frx from '../frx';
import type { GraphStore } from '../graph_store';
import * as project from '../project';
import * as queries from '../queries';
import type { AppGraph } from '../queries';
import type { EditorMessage, PageMessage, Tab } from '../page/picture';
import * as resolve from '../resolve';
import { PAGE_SCRIPTS, buildHtml, drawable, unreadableHtml } from './html';
import { picture } from './picture';

let panel: vscode.WebviewPanel | null = null;

/**
 * The store the open panel draws from, and the subscription that redraws it.
 * Replaced when the session is (see [followSession]): a store belongs to one
 * project session and closes with it.
 */
let source: { store: GraphStore; sub: vscode.Disposable } | null = null;

/**
 * What the open page holds: nothing yet, the sentence a first failed read
 * leaves, or a picture — kept as the JSON it was drawn from, which is how an
 * unchanged graph is recognised and not sent again.
 */
let page: { kind: 'empty' } | { kind: 'unreadable' } | { kind: 'picture'; json: string } = { kind: 'empty' };

/** What the Map was opened to show: a row, one of its views, or both. */
export interface MapTarget {
  id?: string;
  tab?: Tab;
}

/** What it was opened to show, until there is a picture to show it in. */
let wanted: MapTarget | null = null;

/**
 * Open (or reveal) the FRX Map on the session's graph, and keep it drawn.
 *
 * The Map reads nothing of its own. It draws from the session's `GraphStore` —
 * the read the tree and the pickers share — and redraws as the store changes:
 * after every change on disk, not only on the next open or ↻.
 *
 * @param store the live session's graph, or null when there is no session
 * @param target where to stand and in which view; as the reader left it without
 */
export async function showMap(
  context: vscode.ExtensionContext,
  store: GraphStore | null,
  target?: MapTarget,
): Promise<void> {
  // Resolved for what it explains, and for nothing else: no project, or no frx
  // to read one with — with the Install and Settings buttons either way.
  const ready = await project.resolveTarget(context, store?.root ?? null);
  if (!ready || !store) return;

  const view = (panel ??= openPanel(context));
  follow(context, view, store);
  view.reveal();
  wanted = target ?? null;
  // What is known now is drawn now; a read still in flight draws itself when
  // it lands, through `follow`. A newest read that failed is read again here
  // (see `GraphStore.current`): fixing what broke it is often why the Map is
  // being opened.
  if (store.latest !== undefined) draw(context, view, store.latest);
  await explain(view, store, store.current());
}

/**
 * Point the open Map at the live session's graph — called whenever the
 * session is replaced.
 *
 * The store it followed belongs to the closed session, whose reads are
 * aborted and which nothing refreshes: left on it, ↻ answered "could not read
 * the app graph" and the picture stayed on the old project for good. With no
 * project left the panel keeps its last picture and follows nothing, and ↻
 * says there is no project.
 */
export function followSession(context: vscode.ExtensionContext, store: GraphStore | null): void {
  if (!panel) return;
  if (!store) {
    source?.sub.dispose();
    source = null;
    return;
  }
  follow(context, panel, store);
  if (store.latest !== undefined) draw(context, panel, store.latest);
}

/** Redraw [view] whenever [store] changes, dropping the store it followed before. */
function follow(context: vscode.ExtensionContext, view: vscode.WebviewPanel, store: GraphStore): void {
  if (source?.store === store) return;
  source?.sub.dispose();
  source = { store, sub: store.onDidChange((graph) => draw(context, view, graph)) };
}

/**
 * Draw [graph] into [view], or keep what is there when frx could not be read.
 *
 * A failed read used to be drawn as an app with nothing in it — the one
 * picture that is certainly wrong, and indistinguishable from an empty
 * project. The last picture stays; the first read has none to keep, and says
 * why instead. Saying so out loud is [explain]'s, for a read someone asked for:
 * the store also reads on every change on disk, and a failure nobody asked
 * about is not worth a popup.
 *
 * **Drawn in place.** The page is loaded once, with its first picture, and
 * every later one is posted to it and drawn into the page as it stands (see
 * `render` in the page script). Loaded afresh for each change — which the
 * store makes on every save — the page flashed, and lost its scroll and every
 * open list, whether or not the graph had changed at all. So an unchanged
 * picture is not sent, and a hidden panel is sent nothing: it is drawn from
 * the store's newest graph when it is shown again, since a page nobody can
 * see lays itself out at no size.
 */
function draw(context: vscode.ExtensionContext, view: vscode.WebviewPanel, graph: AppGraph | null): void {
  // The panel can be closed while a read runs — seconds on the `dart run`
  // fallback — and drawing into a disposed one throws.
  if (panel !== view || !source) return;
  if (!graph) {
    if (page.kind === 'empty') {
      view.webview.html = unreadableHtml();
      page = { kind: 'unreadable' };
    }
    return;
  }
  if (page.kind === 'picture' && !view.visible) return;
  const post = (message: EditorMessage) => void view.webview.postMessage(message);
  const drawn = picture(graph, source.store.root);
  const json = JSON.stringify(drawable(drawn));
  if (page.kind === 'picture') {
    if (page.json !== json) post({ type: 'picture', picture: drawable(drawn) });
  } else {
    const asset = (name: string) =>
      view.webview.asWebviewUri(vscode.Uri.joinPath(context.extensionUri, 'media', 'map', name)).toString();
    view.webview.html = buildHtml(drawn, {
      css: asset('map.css'),
      js: PAGE_SCRIPTS.map(asset),
      cspSource: view.webview.cspSource,
    });
  }
  page = { kind: 'picture', json };
  // After the picture, which may be the first to hold the row. A page still
  // loading is handed its messages once it has.
  if (wanted) post({ type: 'show', ...wanted });
  wanted = null;
}

/**
 * Say that a read asked for — an open, a ↻ — came back empty-handed.
 *
 * Unless the one who asked is gone by the time it lands: the panel closed, the
 * session replaced, or a newer read started, which answers for itself. A
 * failing read on the `dart run` fallback takes seconds, and its popup used to
 * arrive for a Map that was no longer there.
 */
async function explain(
  view: vscode.WebviewPanel,
  store: GraphStore,
  read: Promise<AppGraph | null>,
): Promise<void> {
  const graph = await read;
  if (graph || panel !== view || source?.store !== store || !store.isNewest(read)) return;
  frx.output().show(true);
  vscode.window.showErrorMessage(
    'FRX: the Map could not read the app graph (`frx graph` failed) — see the FRX output.',
  );
}

function openPanel(context: vscode.ExtensionContext): vscode.WebviewPanel {
  const created = vscode.window.createWebviewPanel(
    'frxMap',
    'FRX Map',
    vscode.ViewColumn.Active,
    {
      enableScripts: true,
      retainContextWhenHidden: true,
      // The page's stylesheet and script live under media/; nothing else of
      // the extension's is the webview's to read.
      localResourceRoots: [vscode.Uri.joinPath(context.extensionUri, 'media')],
    },
  );
  page = { kind: 'empty' };
  created.onDidDispose(() => {
    if (panel !== created) return;
    panel = null;
    source?.sub.dispose();
    source = null;
    page = { kind: 'empty' };
    wanted = null;
  });
  // Shown again: draw what changed while it was hidden.
  created.onDidChangeViewState(() => {
    const latest = source?.store.latest;
    if (created.visible && latest !== undefined) draw(context, created, latest);
  });
  created.webview.onDidReceiveMessage((m: PageMessage) => {
    if (m?.type === 'open' && m.file) {
      vscode.commands.executeCommand(
        'vscode.open',
        vscode.Uri.file(m.file),
        selectionAt({ line: m.line, column: m.column }),
      );
    } else if (m?.type === 'refresh') {
      // Read again; the store tells the panel, and the tree, when it lands.
      // Following nothing means the workspace holds no project, which the
      // preamble says the way every command does.
      if (!source) return void project.resolveTarget(context, null);
      void explain(created, source.store, source.store.refresh());
    } else if (m?.type === 'routes' || m?.type === 'flow') {
      void answer(context, created, m);
    } else if (m?.type === 'diagram') {
      void showDiagram(context, source?.store.root ?? null, m.page);
    }
  });
  return created;
}

/**
 * Read what the page's *Navigation* or *Flow* view asked for, and hand it over.
 *
 * Not from the graph: `frx flow` knows the order things happen in, the condition
 * each is under and how a hop is made, which the graph's edges do not carry. An
 * answer for a project the panel no longer follows is dropped.
 */
async function answer(
  context: vscode.ExtensionContext,
  view: vscode.WebviewPanel,
  asked: Extract<PageMessage, { type: 'routes' | 'flow' }>,
): Promise<void> {
  const store = source?.store;
  if (!store) return;
  const inv = await resolve.resolveFrx(context, store.root);
  const said: EditorMessage =
    asked.type === 'routes'
      ? { type: 'routes', routes: inv && (await queries.routes(inv, store.root)) }
      : { type: 'flow', page: asked.page, flow: inv && (await queries.flow(inv, asked.page, store.root)) };
  if (panel === view && source?.store === store) void view.webview.postMessage(said);
}
