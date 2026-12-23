// FRX Map — what the page's scripts share: the picture being drawn, the rows by
// id, where the reader stands, and how a name is written.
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
type Relation = import('./picture').Relation;
type PageState = import('./picture').PageState;
type PageMessage = import('./picture').PageMessage;
type EditorMessage = import('./picture').EditorMessage;
type Place = import('./picture').Place;
type Tab = import('./picture').Tab;
type EdgeKind = import('../generated/graph').EdgeKind;
type NodeKind = import('../generated/graph').NodeKind;

const vscode = acquireVsCodeApi();
const post = (message: PageMessage): void => vscode.postMessage(message);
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
/** What each kind of row is called in a sentence. */
const KIND_WORD: Partial<Record<NodeKind, string>> = {
  page: 'screen',
  consumer: 'connector',
  service: 'service',
  persistor: 'persistor',
  substate: 'slice',
};
/** A row with more regions than this starts folded — see nodeEl(). */
const FOLD_OVER = 3;
/** The rows of the *All* board, by id. */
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
/** The slice an action or a selector is of. */
const sliceOf = new Map<string, string>();
function index(list: PictureNode[], builder: string | null): void {
  for (const n of list) {
    nodes.set(n.id, n);
    if (builder) builderOf.set(n.id, builder);
    for (const o of n.owned || []) {
      nodes.set(o.id, o);
      sliceOf.set(o.id, n.id);
    }
    index(n.built || [], n.id);
  }
}
/** The row `id` is on: itself, or the slice that owns it. */
const rowIdOf = (id: string): string => sliceOf.get(id) ?? id;

// What the page remembers across a reload: the view, the way here, and which
// rows are folded. A newer picture is drawn into the page as it stands, so these
// outlive that by themselves; but the page is still loaded afresh — by the
// webview, or when a Map whose first read failed gets its first picture —
// and losing your place would be the page undoing your last action.
const remembered: PageState = vscode.getState() || {};
let tab: Tab = remembered.tab ?? 'state';
/** Whether *State* shows every row at once rather than one and its neighbours. */
let all = remembered.all ?? false;
/** The way here, oldest first; the last is where the reader stands. */
let trail: Place[] = remembered.trail ?? [];
const here = (): Place | undefined => trail.at(-1);
const folded = new Set<string>(remembered.folded || []);
/**
 * Which column the last draw placed — 0 actors, 1 state, -1 neither yet.
 * Remembered with the folds: a reload starts the page over, and the
 * placement a fold was allowed to keep (see place()) would otherwise be
 * re-decided from scratch on a reload that changed nothing.
 */
let placed: number = remembered.placed ?? -1;
function remember(): void {
  vscode.setState({ tab, all, trail, folded: [...folded], placed });
}
/**
 * Whether the reader has already been shown the row — then its fold is
 * theirs, and a row seen for the first time with many regions starts
 * folded. On a page that comes back with remembered folds every row counts
 * as seen: what was remembered is the reader's choice, in full.
 */
let seen: (id: string) => boolean = remembered.folded ? () => true : () => false;
/**
 * The lists shown whole rather than cut or counted: a row's actions and
 * selectors on the board, a section of the card. Held here, not on the element,
 * so a newer picture keeps them open.
 */
const expanded = new Set<string>();

/** The element with `id`, which the page's own HTML guarantees is there. */
function byId(id: string): HTMLElement {
  return document.getElementById(id)!;
}

/** An element of `tag` and `className`, holding `children`. */
function make<K extends keyof HTMLElementTagNameMap>(
  tag: K,
  className = '',
  ...children: (Node | string)[]
): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  if (className) el.className = className;
  el.append(...children);
  return el;
}

/** A button that runs `act`. */
function button(className: string, act: () => void, ...children: (Node | string)[]): HTMLButtonElement {
  const el = make('button', className, ...children);
  el.type = 'button';
  el.addEventListener('click', act);
  return el;
}

/**
 * A name of the source, free to break where its words meet:
 * `SettingsAppearance|Preferences|Connector`, `log_in|_page`, `/orders|/:id`.
 *
 * A class name has no space to break at, so a long one either ran out of its
 * box or was cut — and what tells two long names apart is mostly at the end,
 * which is what a cut takes. The breaks are hints, not characters: nothing is
 * added to what is copied or read aloud.
 */
function named(text: string): DocumentFragment {
  const out = document.createDocumentFragment();
  text.split(/(?<=[a-z0-9])(?=[A-Z])|(?=[_./-])/).forEach((part, i) => {
    if (i) out.append(document.createElement('wbr'));
    out.append(part);
  });
  return out;
}

/** [named], in a list: goes to the next line whole, and breaks inside only when wider than one. */
const whole = (text: string): HTMLElement => make('span', 'whole', named(text));

/** What each thing on a card is marked with, as the strokes of a 16×16 drawing. */
const ICONS = {
  action: 'M9 1.5 3.5 9H7.5L6.5 14.5 12.5 6.5H8.5Z',
  field: 'M2.5 4.5h11v7h-11z M5.5 8h5',
  computed: 'M11.5 2.5c-2-.8-3 .3-3.3 2L6.8 12c-.3 1.6-1.3 2-2.8 1.5 M5 6.5h6',
};
type Icon = keyof typeof ICONS;

/** A drawing rather than a character: ⚡ comes out as a coloured emoji in some fonts. */
function iconEl(icon: Icon): SVGSVGElement {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 16 16');
  svg.setAttribute('class', 'icon ' + icon);
  svg.setAttribute('aria-hidden', 'true');
  const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
  path.setAttribute('d', ICONS[icon]);
  svg.append(path);
  return svg;
}

const plural = (n: number, noun: string): string => `${n} ${noun}${n === 1 ? '' : 's'}`;

function open(n: Pick<PictureNode, 'file' | 'line' | 'column'> | null | undefined): void {
  if (n?.file) post({ type: 'open', file: n.file, line: n.line, column: n.column });
}
