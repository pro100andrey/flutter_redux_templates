// FRX Map — *All*: the hover over the two columns, what a click does there, and
// the gaps under them.

/** The row the pointer is on, or null. Held, because a redraw has to restore it. */
let focused: string | null = null;
/** The wires as drawn, in order, for the focus to light without asking the DOM. */
let wires: SVGPathElement[] = [];
/** By row id: the wires that touch the row, and the rows at their far ends. */
let touching = new Map<string, { wires: Set<SVGPathElement>; rows: Set<string> }>();

/**
 * Dim everything the row under the pointer is not attached to, and say what it is.
 *
 * The cheapest large win in legibility: it changes nothing about what the
 * picture contains, and lets a reader isolate one row's relations without
 * following a line through the ones that cross it.
 *
 * Attached is direct — the rows this one relates to, and the wires between.
 * Not the transitive neighbourhood: "what does this touch" is the question a
 * reader hovers to ask, and following it further is what a click is for. Read
 * off the wires as drawn, so a folded row is attached to whatever its regions'
 * lines now reach.
 *
 * Re-applied after every redraw, not only on hover. Expanding a row rebuilds
 * every wire from scratch, and the pointer never leaves the row while you do
 * it — so nothing would fire, and the picture would sit there with the
 * focused row's own relations dimmed along with the rest.
 */
function applyFocus(): void {
  const board = byId('board');
  const at = focused === null ? undefined : touching.get(focused);
  board.classList.toggle('focusing', focused !== null);
  for (const wire of wires) wire.classList.toggle('lit', !!at?.wires.has(wire));
  for (const [id, box] of boxes) box.classList.toggle('lit', id === focused || !!at?.rows.has(id));
  speak(focused === null ? null : { parts: aboutRow(nodes.get(focused)!) });
}

/** The row an event landed on, by the id every row's element carries — or null. */
function rowOf(target: EventTarget | null): string | null {
  const row = target instanceof Element ? target.closest<HTMLElement>('.node') : null;
  const id = row?.dataset.id;
  return id !== undefined && boxes.has(id) ? id : null;
}

function listenOnBoard(): void {
  const board = byId('board');
  const focus = (id: string | null) => {
    if (id === focused) return;
    focused = id;
    applyFocus();
  };
  // One listener on the board, resolving to the innermost row under the
  // pointer — a row nested in another is inside its builder's box, and a
  // per-row enter/leave pair would light the builder on the way in and
  // let go of everything on the way out. A line is not a row: crossing one
  // keeps the focus, so its own tooltip can be read.
  board.addEventListener('mouseover', (event) => {
    if (event.target instanceof Element && event.target.closest('svg')) return;
    focus(rowOf(event.target));
  });
  // And off the board without the pointer moving: scrolling slides the
  // rows out from under it, and the browser then says where the pointer
  // is by a mouseover on whatever is there now — which is not the board,
  // so the board's own listeners never hear of it.
  document.addEventListener('mouseover', (event) => {
    if (event.target instanceof Node && !board.contains(event.target)) focus(null);
  });
  // Away from the panel entirely: opening a file covers it, and a hidden webview
  // is retained rather than unloaded, so the board would come back still dimmed.
  board.addEventListener('pointerleave', () => focus(null));
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) focus(null);
  });
  // A row stands in the middle when it is clicked, and a thing in its list with
  // it. The counts keep their own click: they open the list.
  board.addEventListener('click', (event) => {
    if (!(event.target instanceof Element) || event.target.closest('.count, .regions, svg')) return;
    const item = event.target.closest<HTMLElement>('.owned li')?.dataset.id;
    const row = rowOf(event.target);
    if (row) go({ row, item: item && cardIdOf(item) });
  });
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
  const box = make('div', 'gaps', make('h2', '', `⚠ ${data.gaps.length} unresolved edge(s)`));
  for (const [why, gaps] of Map.groupBy(data.gaps, (g) => g.why)) {
    box.append(make('p', 'why', why));
    for (const g of gaps) {
      const row = make('div', 'gap', make('code', '', named(g.what)));
      if (g.at) row.append(make('code', 'at', named(g.at)));
      box.append(row);
    }
  }
  into.append(box);
}
