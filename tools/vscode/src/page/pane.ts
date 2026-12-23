// FRX Map — what the picture says in words: the focused row's relations in the
// pane, what lights up with it, and the gaps under the board.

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
    const byFar = Map.groupBy(groups.get(group)!, (entry) => entry.far.id);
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
  const byWhy = Map.groupBy(data.gaps, (g) => g.why);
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
