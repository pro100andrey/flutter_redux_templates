// FRX Map — the two columns of rows: building them, folding them, and sizing
// each column to what it holds.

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
