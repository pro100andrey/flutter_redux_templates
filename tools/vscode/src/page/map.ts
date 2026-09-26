// FRX Map — the page's own script.
//
// Runs inside the webview, against the picture `src/map.ts` folded out of the
// wiring graph and handed over in the `#picture` JSON block. It used to live
// inside a template literal in map.ts, which put it behind two levels of
// escaping that TypeScript checked neither of: a lone `\n` in a string became
// a real newline in the emitted script and the whole page stopped parsing,
// with nothing anywhere saying why. Then it was a JavaScript file, one level
// out, that `map.test.ts` parsed — and that TypeScript still did not check,
// so the picture's contract was typed on the side that builds it and taken
// on trust on the side that draws it. Now it is this file, compiled by
// `tsconfig.page.json` to `media/map/map.js`, against the same
// `picture.d.ts` the extension uses.
//
// Plain script, no modules: the webview loads it by URI under a CSP that
// allows exactly this file, by nonce. The types are reached by `import()` in
// type position, which — unlike an `import` statement — leaves the file a
// script.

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

function nodeEl(n: PictureNode): HTMLElement {
  const el = document.createElement('div');
  el.className = 'node k-' + n.kind;
  el.dataset.id = n.id;
  // The head is the row's own content; what it builds comes after, inside
  // the same box, so the focus rule can dim one without the other.
  const head = document.createElement('div');
  head.className = 'head';
  el.appendChild(head);
  const t = document.createElement('div');
  t.className = 't';
  t.textContent = n.title;
  if (n.file) t.addEventListener('click', () => open(n));
  else t.style.cursor = 'default';
  const s = document.createElement('div');
  s.className = 's';
  s.textContent = n.subtitle;
  head.append(t, s);

  // Actions and selectors arrive as a count and expand on demand — the whole
  // reason the view stays readable as the app grows.
  if (n.owned && n.owned.length) {
    const wrap = document.createElement('div');
    wrap.className = 'owned';
    const actions = n.owned.filter((o) => o.kind === 'action').length;
    const selectors = n.owned.length - actions;
    const list = document.createElement('ul');
    list.hidden = !expanded.has(n.id);
    for (const o of n.owned) {
      const li = document.createElement('li');
      li.textContent = o.title;
      li.title = o.kind;
      li.addEventListener('click', () => open(o));
      list.appendChild(li);
    }
    const label = () =>
      (expanded.has(n.id) ? '▾ ' : '▸ ') +
      [actions ? actions + (actions === 1 ? ' action' : ' actions') : null,
       selectors ? selectors + (selectors === 1 ? ' selector' : ' selectors') : null]
        .filter(Boolean).join(' · ');
    const count = document.createElement('div');
    count.className = 'count';
    count.textContent = label();
    count.addEventListener('click', () => {
      if (expanded.has(n.id)) expanded.delete(n.id);
      else expanded.add(n.id);
      list.hidden = !expanded.has(n.id);
      count.textContent = label();
      draw();
    });
    wrap.append(count, list);
    head.appendChild(wrap);
  }
  // What it builds folds the same way, for the same reason: a screen with
  // ten regions is one row of the overview and ten of the detail. A row
  // with many regions starts folded — the overview is what a reader
  // arrives for — and the choice is remembered.
  if (n.built && n.built.length) {
    if (!seen(n.id) && n.built.length > FOLD_OVER) folded.add(n.id);
    const count = n.built.length;
    const toggle = document.createElement('div');
    toggle.className = 'regions';
    const label = () =>
      (folded.has(n.id) ? '▸ ' : '▾ ') + count + (count === 1 ? ' region' : ' regions');
    toggle.textContent = label();
    toggle.addEventListener('click', () => {
      if (folded.has(n.id)) folded.delete(n.id);
      else folded.add(n.id);
      el.classList.toggle('folded', folded.has(n.id));
      toggle.textContent = label();
      remember();
      draw();
    });
    head.appendChild(toggle);
    const built = document.createElement('div');
    built.className = 'built';
    for (const b of n.built) built.appendChild(nodeEl(b));
    el.appendChild(built);
    el.classList.toggle('folded', folded.has(n.id));
  }
  boxes.set(n.id, el);
  return el;
}

/** The two columns, by the id of the element that holds each. */
type Column = 'actors' | 'state';

/** The element with `id`, which the page's own HTML guarantees is there. */
function byId(id: string): HTMLElement {
  return document.getElementById(id)!;
}

function fill(id: Column, list: PictureNode[]): void {
  const rows = document.querySelector<HTMLElement>('#' + id + ' .rows')!;
  rows.replaceChildren();
  if (!list.length) {
    const e = document.createElement('div');
    e.className = 'node empty';
    e.textContent = 'none';
    rows.appendChild(e);
    return;
  }
  for (const n of list) rows.appendChild(nodeEl(n));
}

/**
 * Size each column to its widest row, so nothing wraps and nothing spills.
 *
 * A fixed width was right for two flat columns of short names and wrong
 * for everything since: a name three levels deep has lost 72px to indents
 * before it starts, and a narrow panel had flex squeezing the columns
 * until a count broke across two lines. The width is a property of the
 * content — the longest name at its own indent — so it is measured, once,
 * before the first draw. Expanding a row changes heights, not this.
 *
 * The layout engine does the measuring: with every line kept to one line,
 * a column at `max-content` is exactly as wide as its widest line at its
 * own indent, folds and lists included. Measured with every row unfolded
 * and every list of actions and selectors shown, so neither a fold nor an
 * expand changes the width — a hidden name has no width, and a column
 * sized without the lists held its heads and spilled an action name past
 * its edge the moment a reader expanded the row. This used to walk the
 * lines itself, by a selector naming every element that can carry text,
 * and that selector is what the lists were missing from.
 */
function fit(): void {
  const wasFolded = [...document.querySelectorAll('.node.folded')];
  for (const el of wasFolded) el.classList.remove('folded');
  const wasHidden = [...document.querySelectorAll<HTMLElement>('.owned ul')].filter((ul) => ul.hidden);
  for (const ul of wasHidden) ul.hidden = false;
  const cols = (['actors', 'state'] as const).map(byId);
  for (const col of cols) col.style.width = 'max-content';
  const widths = cols.map((col) => col.getBoundingClientRect().width);
  cols.forEach((col, i) => {
    // A little air after the longest line; bounded so one absurd name
    // cannot take the panel, and so an empty column still looks like one.
    col.style.width = Math.min(480, Math.max(160, Math.ceil(widths[i]) + 6)) + 'px';
  });
  for (const ul of wasHidden) ul.hidden = true;
  for (const el of wasFolded) el.classList.add('folded');
}

/** The row an id is drawn on: itself, or the folded row it is under. */
function shownAs(id: string): string {
  let at = id;
  let builder = builderOf.get(at);
  while (builder !== undefined) {
    if (folded.has(builder)) at = builder;
    builder = builderOf.get(builder);
  }
  return at;
}

/** A line as drawn: the picture's edges between two shown rows, merged. */
interface Line {
  from: string;
  to: string;
  side: PictureEdge['side'];
  kinds: Set<string>;
  /** Whether any of it changes state: the colour, and what is drawn last. */
  changes: boolean;
  edges: PictureEdge[];
}

/**
 * The lines to draw: the picture's edges, each end moved to the row it is
 * shown on, and lines that now join the same two rows merged. What a folded
 * region did to state is still there, on its builder — the same fold that
 * puts an action's edges on its substate. A line with both ends on one row
 * is a region relating to its own builder, which the fold has said already.
 */
function lines(): Line[] {
  const byPair = new Map<string, Line>();
  for (const e of data.edges) {
    const from = shownAs(e.from), to = shownAs(e.to);
    if (from === to) continue;
    const key = from < to ? from + '|' + to : to + '|' + from;
    let line = byPair.get(key);
    if (!line) {
      line = { from, to, side: e.side, kinds: new Set(), changes: false, edges: [] };
      byPair.set(key, line);
    }
    line.edges.push(e);
    for (const r of e.relations) {
      line.kinds.add(r.kind);
      if (EFFECT[r.kind] === 'changes') line.changes = true;
    }
  }
  return [...byPair.values()];
}

/** Where along a row's edge a line end attaches: the `slot`th of `of`. */
interface Slot {
  slot: number;
  of: number;
}

/**
 * Where along its row each end of each line attaches.
 *
 * A slot per line end, spread along the row's edge so two lines never leave
 * one point, ordered by where the far end lands so a row's fan does not
 * cross itself. By the far end's height on the page rather than its row
 * number: the rows are placed, and a fold changes which rows there are.
 */
function slotsOf(drawn: Line[], rectOf: (id: string) => DOMRect): { from: Slot; to: Slot }[] {
  const ends = new Map<string, number[]>();
  drawn.forEach((line, index) => {
    pushInto(ends, line.from, index);
    pushInto(ends, line.to, index);
  });
  const centre = (id: string) => {
    const r = rectOf(id);
    return r.top + r.height / 2;
  };
  // Every end is filled below: each line was listed under both its rows.
  const slots = drawn.map(() => ({}) as { from: Slot; to: Slot });
  for (const [node, indices] of ends) {
    const ordered = indices
      .map((index, arrival) => {
        const line = drawn[index];
        return { index, arrival, y: centre(line.from === node ? line.to : line.from) };
      })
      .sort((a, b) => a.y - b.y || a.arrival - b.arrival);
    ordered.forEach(({ index }, slot) => {
      const end = drawn[index].from === node ? 'from' : 'to';
      slots[index][end] = { slot, of: ordered.length };
    });
  }
  return slots;
}

/** The ids of a row and everything nested under it. */
function idsUnder(n: PictureNode): string[] {
  return [n.id].concat((n.built || []).flatMap(idsUnder));
}

/**
 * Place the shorter column's rows level with what they relate to.
 *
 * Two columns of very different length — thirty-four rows facing nine — put
 * every line on a long diagonal into a short stack, and the lines bundled
 * into a rope beside the taller column. The order was right; the heights
 * were not. Each top-level row of the shorter column is set at the mean
 * height of the rows across from it, kept in order and apart, so a line
 * runs level to the row it names. The taller column stays in flow: it is
 * what the page scrolls by.
 *
 * Runs on every draw, because expanding or folding a row changes the
 * heights it is measured against. Positions are absolute inside the
 * column's own row container, so the measured widths — and so the heights
 * — are those of the flow layout.
 */
function place(): void {
  const cols = (['actors', 'state'] as const).map((id) => ({
    rows: document.querySelector<HTMLElement>('#' + id + ' .rows')!,
    nodes: data[id],
  }));
  // Back to flow before measuring — the class *and* the height the last
  // placement set. The height stayed, so the column placed last time
  // measured as the height it was stretched to rather than its own, and
  // whichever column had been placed read as the taller one on the next
  // draw: every expand, fold and resize handed the placement to the other
  // column, and the picture jumped from one arrangement to the other.
  for (const c of cols) {
    c.rows.classList.remove('placed');
    c.rows.style.height = '';
  }
  const natural = cols.map((c) => c.rows.getBoundingClientRect().height);
  // The shorter column moves. Neither, when the two are the same height:
  // then placing gains nothing and the picture stays a list.
  let shorter = natural[0] < natural[1] ? 0 : natural[1] < natural[0] ? 1 : -1;
  // And keeps moving, once it does. Expanding one row of the placed column
  // made it the taller one by a few lines, and the rule alone then handed
  // the placement across: the other column re-arranged itself and the one
  // just expanded fell back into a stack — every row on the page moved for
  // a click on one. The column placed last time stays placed until the
  // other is shorter by half, which is a picture that really has changed
  // shape, not a row that opened.
  if (placed >= 0 && shorter !== placed && natural[placed] < natural[1 - placed] * 2) {
    shorter = placed;
  }
  if (shorter < 0 || !cols[shorter].nodes.length) return;
  if (placed !== shorter) {
    placed = shorter;
    remember();
  }
  const moving = cols[shorter];
  const facing = cols[1 - shorter].rows.getBoundingClientRect();

  const centreOf = (id: string): number | null => {
    const box = boxes.get(shownAs(id));
    if (!box) return null;
    const r = box.getBoundingClientRect();
    return r.top + r.height / 2 - facing.top;
  };
  const wanted: { box: HTMLElement; top: number; height: number }[] = [];
  const GAP = 10;
  let cursor = 0;
  for (const n of moving.nodes) {
    const ids = new Set(idsUnder(n));
    const ys: number[] = [];
    for (const e of data.edges) {
      if (e.side !== 'across') continue;
      const far = ids.has(e.from) ? e.to : ids.has(e.to) ? e.from : null;
      if (far === null) continue;
      const y = centreOf(far);
      if (y !== null) ys.push(y);
    }
    const box = boxes.get(n.id)!;
    const height = box.getBoundingClientRect().height;
    // A row with nothing across from it follows the row before it, so the
    // edgeless tail the ordering sank stays a tail.
    const centre = ys.length ? ys.reduce((a, b) => a + b, 0) / ys.length : cursor + height / 2;
    const top = Math.max(cursor, centre - height / 2);
    wanted.push({ box, top, height });
    cursor = top + height + GAP;
  }
  moving.rows.classList.add('placed');
  for (const w of wanted) w.box.style.top = w.top + 'px';
  moving.rows.style.height = (cursor - GAP) + 'px';
}

/**
 * Where a line meets a row: spread along the row's own edge by its slot, so
 * two relations never leave from the same point.
 *
 * Centred on the box's middle, not on a fixed offset from its top. Sizing the
 * fan from the box height while centring it near the top put the first anchor
 * *above* the box — 28px above it, for an expanded substate with eight
 * relations, across the gap and into the row before.
 *
 * boardTop is passed in rather than measured here: this runs twice per line,
 * inside a loop that is appending to the DOM, and reading a rect forces layout.
 */
function anchorY(box: DOMRect, anchor: Slot, boardTop: number): number {
  const half = Math.max(0, box.height / 2 - 4);
  const step = anchor.of > 1 ? Math.min(12, (2 * half) / (anchor.of - 1)) : 0;
  const middle = box.top - boardTop + box.height / 2;
  return middle + (anchor.slot - (anchor.of - 1) / 2) * step;
}

/** The row the pointer is on, or null. Held, because a redraw has to restore it. */
let focused: string | null = null;
/** What the picture is about right now: the hovered row, else the pinned one. */
const current = () => focused || pinned;

/**
 * Dim everything the current row is not attached to.
 *
 * The cheapest large win in legibility: it changes nothing about what the
 * picture contains, and lets a reader isolate one row's relations without
 * following a line through the ones that cross it.
 *
 * Attached is direct — the rows this one relates to, and the wires between.
 * Not the transitive neighbourhood: "what does this touch" is the question a
 * reader hovers to ask, and following it further is what the graph command's
 * inbound walk is for. Read off the wires as drawn, so a folded row is
 * attached to whatever its regions' lines now reach.
 *
 * Re-applied after every redraw, not only on hover. Expanding a row rebuilds
 * every wire from scratch, and the pointer never leaves the row while you do
 * it — so nothing would fire, and the picture would sit there with the
 * focused row's own relations dimmed along with the rest.
 */
function applyFocus(): void {
  const board = byId('board');
  const on = current();
  for (const [id, box] of boxes) box.classList.toggle('pinned', id === pinned);
  if (!on) {
    board.classList.remove('focusing');
    for (const box of boxes.values()) box.classList.remove('lit');
    for (const wire of wires) wire.classList.remove('lit');
    describe(null);
    return;
  }
  // What the row touches was written down when the wires were drawn; this
  // runs on every row the pointer crosses, and used to ask the DOM for every
  // wire each time to find the handful that matter.
  const at = touching.get(on) || { wires: new Set<SVGPathElement>(), rows: new Set<string>() };
  for (const wire of wires) wire.classList.toggle('lit', at.wires.has(wire));
  for (const [id, box] of boxes) box.classList.toggle('lit', id === on || at.rows.has(id));
  board.classList.add('focusing');
  describe(on);
}

/** One line of the pane: the row across, and what the line into it carries. */
interface Entry {
  far: PictureNode;
  /** The action or selector the fold hid, when the relation ends on one. */
  what: PictureNode | null;
  via: string;
  kind: string;
}

/**
 * Say in words what the row's lines mean.
 *
 * The picture gives the shape; this gives the specifics a line cannot carry:
 * which action, through which callback, which selector. Grouped by what the
 * relation does and which way it runs — "changed by" is the first question
 * on arriving at a substate, and it heads the list. One entry per row
 * across, opening that row; under it, the actions and selectors the fold
 * hid, each opening its own, with the trigger beside it.
 */
function describe(id: string | null): void {
  const pane = byId('pane');
  pane.innerHTML = '';
  pane.classList.toggle('idle', !id);
  const n = id === null ? undefined : nodes.get(id);
  if (!id || !n) {
    const hint = document.createElement('div');
    hint.className = 'hint';
    hint.textContent = 'Hover a row to see what its lines mean; click to pin it, Esc to let go.';
    pane.appendChild(hint);
    return;
  }
  const h = document.createElement('h3');
  h.textContent = n.title;
  h.addEventListener('click', () => open(n));
  const kind = document.createElement('div');
  kind.className = 'kind';
  kind.textContent = n.kind + (n.file ? ' · ' + n.file.split(/[\\/]/).slice(-2).join('/') : '');
  pane.append(h, kind);

  const groups = new Map<string, Entry[]>();
  const add = (group: string, entry: Entry) => pushInto(groups, group, entry);
  for (const e of data.edges) {
    const farId = e.from === id ? e.to : e.to === id ? e.from : null;
    if (farId === null) continue;
    // Every edge of the picture joins two drawn nodes; one that did not was
    // reported as a gap and never drawn.
    const far = nodes.get(farId);
    if (!far) continue;
    for (const r of e.relations) {
      const out = (e.from === id) !== r.reversed;
      const what = r.through ? nodes.get(r.through) ?? null : null;
      const entry: Entry = { far, what, via: r.via, kind: r.kind };
      if (EFFECT[r.kind] === 'changes') add(out ? 'Changes' : 'Changed by', entry);
      else if (EFFECT[r.kind] === 'reads') add(out ? 'Reads' : 'Read by', entry);
      else add(out ? r.kind : r.kind + ' ← from', entry);
    }
  }
  const builder = builderOf.get(id);
  const builtBy = builder === undefined ? undefined : nodes.get(builder);
  if (builtBy) add('Built by', { far: builtBy, what: null, via: '', kind: 'builds' });
  for (const b of n.built || []) add('Builds', { far: b, what: null, via: '', kind: 'builds' });

  const order = ['Changed by', 'Changes', 'Read by', 'Reads'];
  const named = [...groups.keys()].sort(
    (a, b) => (order.indexOf(a) + 1 || 99) - (order.indexOf(b) + 1 || 99),
  );
  for (const group of named) {
    const h4 = document.createElement('h4');
    h4.textContent = group;
    if (group === 'Changes' || group === 'Changed by') h4.className = 'changes';
    const ul = document.createElement('ul');
    // One entry per row across, and under it everything behind the line:
    // a connector that dispatches twenty actions into a substate is one
    // relation to read, not twenty lines that start with the same name.
    const byFar = new Map<string, Entry[]>();
    for (const entry of groups.get(group)!) pushInto(byFar, entry.far.id, entry);
    for (const entries of byFar.values()) {
      const far = entries[0].far;
      const li = document.createElement('li');
      const name = document.createElement('span');
      name.className = 'far';
      name.textContent = far.title;
      name.addEventListener('click', () => open(far));
      li.appendChild(name);
      // Under the row: the actions or selectors the fold hid, each with what
      // triggers it, and the triggers of relations the fold did not touch —
      // a page navigating to another says which callback. What triggers them
      // is said once, beside the row, when it is the same for all of them: a
      // page whose every dispatch runs through one callback.
      const vias = new Set(entries.filter((e) => e.via).map((e) => e.via));
      const shared = vias.size === 1 && entries.every((e) => e.via) ? entries[0].via : null;
      if (shared) name.appendChild(viaEl(shared));
      const items = entries.filter((e) => e.what || (e.via && !shared));
      if (items.length) {
        const list = document.createElement('div');
        list.className = 'whats';
        for (const entry of items) {
          const item = document.createElement('span');
          item.className = 'item';
          const what = entry.what;
          if (what) {
            const el = document.createElement('span');
            el.className = 'what';
            el.textContent = what.title;
            el.addEventListener('click', () => open(what));
            item.appendChild(el);
          }
          if (entry.via && !shared) item.appendChild(viaEl(entry.via));
          list.appendChild(item);
        }
        li.appendChild(list);
      }
      ul.appendChild(li);
    }
    pane.append(h4, ul);
  }
}

/** A trigger's name, in the pane's monospace: the callback, the field list. */
function viaEl(via: string): HTMLElement {
  const el = document.createElement('span');
  el.className = 'via';
  el.textContent = ' ' + via;
  return el;
}

/** The row an event landed on, by the id every row's element carries — or null. */
function rowOf(target: EventTarget | null): string | null {
  const row = target instanceof Element ? target.closest<HTMLElement>('.node') : null;
  const id = row?.dataset.id;
  return id !== undefined && boxes.has(id) ? id : null;
}

function focusOnHover(): void {
  const board = byId('board');
  // One listener on the board, resolving to the innermost row under the
  // pointer — a row nested in another is inside its builder's box, and a
  // per-row enter/leave pair would light the builder on the way in and
  // let go of everything on the way out. Moving into the gap between rows
  // resolves to no row, which is the letting go — unless a row is pinned,
  // which is what pinning is for. A line is not a row: crossing one keeps
  // the focus, so its own tooltip can be read.
  board.addEventListener('mouseover', (event) => {
    if (event.target instanceof Element && event.target.closest('svg')) return;
    const id = rowOf(event.target);
    if (id === focused) return;
    focused = id;
    applyFocus();
  });
  // Away from the panel entirely — clicking a title opens a file over it,
  // and a hidden webview is retained rather than unloaded, so the board
  // would come back still dimmed.
  board.addEventListener('pointerleave', () => {
    focused = null;
    applyFocus();
  });
  // And off the board without the pointer moving: scrolling slides the
  // rows out from under it, and the browser then says where the pointer
  // is by a mouseover on whatever is there now — which is not the board,
  // so the board's own listeners never hear of it.
  document.addEventListener('mouseover', (event) => {
    if (focused && event.target instanceof Node && !board.contains(event.target)) {
      focused = null;
      applyFocus();
    }
  });
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) {
      focused = null;
      applyFocus();
    }
  });
  // A click on a row's own surface pins it: the focus stays when the pointer
  // goes, so the pane can be read and the picture scrolled with one row's
  // relations held lit. The title, counts and lists keep their own clicks.
  board.addEventListener('click', (event) => {
    if (event.target instanceof Element && event.target.closest('.t, .count, .regions, .owned li, svg')) return;
    const id = rowOf(event.target);
    if (!id) return;
    pinned = pinned === id ? null : id;
    remember();
    applyFocus();
  });
  document.addEventListener('keydown', (event) => {
    if (event.key !== 'Escape' || !pinned) return;
    pinned = null;
    remember();
    applyFocus();
  });
}

/** The wires as drawn, in order, for the focus to light without asking the DOM. */
let wires: SVGPathElement[] = [];
/** By row id: the wires that touch the row, and the rows at their far ends. */
let touching = new Map<string, { wires: Set<SVGPathElement>; rows: Set<string> }>();

/**
 * Redraw the wires against the current layout (expanding a node moves it).
 *
 * Reads before writes, in that order and once. Every box's rect is taken a
 * single time, and the paths are built off the document and attached in one
 * append at the end: reading a rect after a write to the document makes the
 * browser lay the page out again first, and the loop used to write a path
 * and then read the next line's two rects — a layout per line, on every
 * expand.
 */
function draw(): void {
  place();
  const svg = byId('wires');
  const boardEl = byId('board');
  const board = boardEl.getBoundingClientRect();
  // How far a same-column line may bulge into the margin: the margin is
  // narrower on a narrow panel, and a line past it runs off the page.
  const channel = parseFloat(getComputedStyle(boardEl).paddingLeft) - 8;
  // A line meets a column at the column's edge, not the row's: a nested row
  // is indented inside its builder's box, and a line into its own edge would
  // cut across the box that holds it.
  const colOf = (id: Column) => byId(id).getBoundingClientRect();
  const actorsCol = colOf('actors'), stateCol = colOf('state');
  const edgeX = (id: string, side: 'left' | 'right') =>
    (id.startsWith('substate:') ? stateCol : actorsCol)[side] - board.left;
  const rects = new Map<string, DOMRect>();
  const rectOf = (id: string): DOMRect => {
    let r = rects.get(id);
    if (!r) rects.set(id, (r = boxes.get(id)!.getBoundingClientRect()));
    return r;
  };
  const drawn = lines();
  // Lines that change state are drawn last, so they lie on top: where the
  // bundle is dense a grey line over a blue one hid the answer to the
  // first question the picture is for. The order is otherwise kept.
  drawn.sort((a, b) => Number(a.changes) - Number(b.changes));
  const slots = slotsOf(drawn, rectOf);
  const fragment = document.createDocumentFragment();
  wires = [];
  touching = new Map();
  const touch = (id: string, wire: SVGPathElement, far: string) => {
    let at = touching.get(id);
    if (!at) touching.set(id, (at = { wires: new Set(), rows: new Set() }));
    at.wires.add(wire);
    at.rows.add(far);
  };
  drawn.forEach((line, i) => {
    const ra = rectOf(line.from);
    const rb = rectOf(line.to);
    const y1 = anchorY(ra, slots[i].from, board.top);
    const y2 = anchorY(rb, slots[i].to, board.top);

    let d: string;
    if (line.side === 'across') {
      // A curve, not a chord: two relations that leave one row a few pixels
      // apart and land far apart stay apart the whole way, instead of
      // converging into one stroke near each end.
      const leftFirst = !line.from.startsWith('substate:');
      const x1 = edgeX(line.from, leftFirst ? 'right' : 'left');
      const x2 = edgeX(line.to, leftFirst ? 'left' : 'right');
      const bend = (x2 - x1) * 0.45;
      d = 'M ' + x1 + ' ' + y1 +
          ' C ' + (x1 + bend) + ' ' + y1 +
          ', ' + (x2 - bend) + ' ' + y2 +
          ', ' + x2 + ' ' + y2;
    } else {
      // Out into the margin on its own side and back, rather than across the
      // canvas. The bulge grows with the vertical distance, so an edge that
      // spans many rows arcs wider than one between neighbours and the two
      // do not lie on top of each other.
      const left = line.side === 'left';
      const x1 = edgeX(line.from, left ? 'left' : 'right');
      const x2 = edgeX(line.to, left ? 'left' : 'right');
      const reach = Math.min(channel, 16 + Math.abs(y2 - y1) * 0.25) * (left ? -1 : 1);
      d = 'M ' + x1 + ' ' + y1 +
          ' C ' + (x1 + reach) + ' ' + y1 +
          ', ' + (x2 + reach) + ' ' + y2 +
          ', ' + x2 + ' ' + y2;
    }

    const wire = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    // Every kind the pair relates by, so a line that is navigation among
    // other things still draws dashed — and 'changes' when any of them
    // changes state, which is the colour.
    wire.setAttribute('class', 'wire ' + [...line.kinds].join(' ') + (line.changes ? ' changes' : ''));
    wire.setAttribute('d', d);
    const title = document.createElementNS('http://www.w3.org/2000/svg', 'title');
    // One relation per line, so a bundled line's tooltip reads as a list.
    title.textContent = line.edges
      .flatMap((e) => e.relations.map((r) =>
        (r.reversed ? '← ' : '') + r.kind +
        (r.through && nodes.has(r.through) ? ' ' + nodes.get(r.through)!.title : '') +
        (r.via ? ' (' + r.via + ')' : '')))
      .join('\n');
    wire.appendChild(title);
    fragment.appendChild(wire);
    wires.push(wire);
    touch(line.from, wire, line.to);
    touch(line.to, wire, line.from);
  });
  svg.setAttribute('width', String(board.width));
  svg.setAttribute('height', String(board.height));
  svg.replaceChildren(fragment);
  applyFocus();
}

/**
 * Say where the picture's own edges stop: a diagram reads as exhaustive.
 *
 * Grouped by the reason: the reasons are few and the edges many — seventeen
 * gaps here were two sentences, each said nine and eight times — so the
 * reason heads its group and the edges under it are one line apiece.
 */
function showGaps(): void {
  const into = byId('gaps');
  into.replaceChildren();
  if (!data.gaps.length) return;
  const box = document.createElement('div');
  box.className = 'gaps';
  const h = document.createElement('h2');
  h.textContent = '⚠ ' + data.gaps.length + ' unresolved edge(s)';
  box.appendChild(h);
  const byWhy = new Map<string, Drawable['gaps']>();
  for (const g of data.gaps) pushInto(byWhy, g.why, g);
  for (const [why, gaps] of byWhy) {
    const p = document.createElement('p');
    p.className = 'why';
    p.textContent = why;
    box.appendChild(p);
    for (const g of gaps) {
      const row = document.createElement('div');
      row.className = 'gap';
      const code = document.createElement('code');
      code.textContent = g.what;
      row.appendChild(code);
      if (g.at) {
        const at = document.createElement('code');
        at.className = 'at';
        at.textContent = g.at;
        row.appendChild(at);
      }
      box.appendChild(row);
    }
  }
  into.appendChild(box);
}

/**
 * Draw [next] into the page as it stands.
 *
 * How the page refreshes. It used to be reloaded whole for every change the
 * editor saw — a new document, so the scroll went back to the top, every
 * list of actions folded back to its count, and the page flashed while it
 * loaded, on each save of a reducer body. Drawn in place, what the reader
 * did to the picture stays: the scroll, the folds, the open lists and the
 * pinned row, unless the row itself is gone.
 */
function render(next: Drawable): void {
  data = next;
  nodes.clear();
  builderOf.clear();
  boxes.clear();
  index(data.actors.concat(data.state), null);
  if (pinned !== null && !nodes.has(pinned)) {
    pinned = null;
    remember();
  }
  if (focused !== null && !nodes.has(focused)) focused = null;
  fill('actors', data.actors);
  fill('state', data.state);
  fit();
  draw();
  showGaps();
  const shown = new Set(nodes.keys());
  seen = (id) => shown.has(id);
}

render(data);
window.addEventListener('resize', draw);
focusOnHover();
window.addEventListener('message', (event: MessageEvent<EditorMessage>) => {
  if (event.data?.type === 'picture') render(event.data.picture);
});
byId('refresh').addEventListener('click', () => vscode.postMessage({ type: 'refresh' }));
