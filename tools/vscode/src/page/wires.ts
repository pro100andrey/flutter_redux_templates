// FRX Map — the lines between the rows: which are drawn, where the rows are
// placed to meet them, and the paths themselves.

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
