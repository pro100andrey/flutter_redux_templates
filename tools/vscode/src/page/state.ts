// FRX Map — what the page's scripts share: the picture being drawn, the rows by
// id, and what the reader has folded, opened and pinned.
//
// The page is plain scripts, no modules: the webview loads each by URI under a
// CSP that allows exactly these files, by nonce, and they share one global
// scope — in the order `PAGE_SCRIPTS` (src/map/html.ts) lists them, this first
// and map.ts, which draws, last. Compiled by `tsconfig.page.json` to
// `media/map/`, against the same `picture.d.ts` the extension uses. The types
// are reached by `import()` in type position, which — unlike an `import`
// statement — leaves a file a script.

type Drawable = import('./picture').Drawable;
type PictureNode = import('./picture').PictureNode;
type PictureEdge = import('./picture').PictureEdge;
type PageState = import('./picture').PageState;
type EditorMessage = import('./picture').EditorMessage;
type EdgeKind = import('../generated/graph').EdgeKind;

const vscode = acquireVsCodeApi();
/**
 * The picture being drawn: the one handed over in the `#picture` JSON block
 * — so a value can never be code — until the editor sends a newer one.
 */
let data: Drawable = JSON.parse(document.getElementById('picture')!.textContent!);
/**
 * What a relation does to state, by its kind: changes it, reads it, or neither.
 *
 * A `Record` over the generated kinds, so a kind the CLI adds stops the page
 * compiling until it is classified here, where a set of the known ones would
 * send it down the "neither" branch unremarked. One newer than this build still
 * arrives at runtime, and reads as neither.
 */
const EFFECT: Record<EdgeKind, 'changes' | 'reads' | 'other'> = {
  dispatches: 'changes',
  writes: 'changes',
  restores: 'changes',
  uses: 'reads',
  reads: 'reads',
  navigates: 'other',
  builds: 'other',
  waitsFor: 'other',
};
/** A row with more of them than this starts folded — see fold(). */
const FOLD_OVER = 3;
const boxes = new Map<string, HTMLElement>();
/** Append `value` to the list under `key`, starting the list if there is none. */
function pushInto<K, V>(into: Map<K, V[]>, key: K, value: V): void {
  const list = into.get(key);
  if (list) list.push(value);
  else into.set(key, [value]);
}
/** Every node by id — rows, and the actions and selectors a row owns. */
const nodes = new Map<string, PictureNode>();
/** A row's builder, by the nesting drawn. */
const builderOf = new Map<string, string>();
function index(list: PictureNode[], builder: string | null): void {
  for (const n of list) {
    nodes.set(n.id, n);
    if (builder) builderOf.set(n.id, builder);
    index(n.owned || [], null);
    index(n.built || [], n.id);
  }
}

// What the page remembers across a reload: which rows are folded and which
// is pinned. A newer picture is drawn into the page as it stands, so these
// outlive that by themselves; but the page is still loaded afresh — by the
// webview, or when a Map whose first read failed gets its first picture —
// and losing the fold you just made would be the page undoing your last
// action.
const remembered: PageState = vscode.getState() || {};
const folded = new Set<string>(remembered.folded || []);
/** Checked against each picture as it arrives — see render(). */
let pinned: string | null = remembered.pinned ?? null;
/**
 * Which column the last draw placed — 0 actors, 1 state, -1 neither yet.
 * Remembered with the folds: a reload starts the page over, and the
 * placement a fold was allowed to keep (see place()) would otherwise be
 * re-decided from scratch on a reload that changed nothing.
 */
let placed: number = remembered.placed ?? -1;
function remember(): void {
  vscode.setState({ folded: [...folded], pinned, placed });
}
/**
 * Whether the reader has already been shown the row — then its fold is
 * theirs, and a row seen for the first time with many regions starts
 * folded. On a page that comes back with remembered folds every row counts
 * as seen: what was remembered is the reader's choice, in full.
 */
let seen: (id: string) => boolean = remembered.folded ? () => true : () => false;
/**
 * The rows whose actions and selectors are listed rather than counted.
 * Held here, not on the row, so a newer picture keeps them open.
 */
const expanded = new Set<string>();

function open(n: PictureNode | null | undefined): void {
  if (n && n.file) vscode.postMessage({ type: 'open', file: n.file, line: n.line, column: n.column });
}

/** The row the pointer is on, or null. Held, because a redraw has to restore it. */
let focused: string | null = null;
/** What the picture is about right now: the hovered row, else the pinned one. */
const current = () => focused || pinned;

/** The wires as drawn, in order, for the focus to light without asking the DOM. */
let wires: SVGPathElement[] = [];
/** By row id: the wires that touch the row, and the rows at their far ends. */
let touching = new Map<string, { wires: Set<SVGPathElement>; rows: Set<string> }>();
