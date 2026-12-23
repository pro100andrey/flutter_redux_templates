// FRX Map — *State*: one row in the middle, what it takes from on its left, what
// it reaches on its right.
//
// The whole app at once is a shape, and only while it is small: on a console of
// a hundred rows it is a hundred and twenty lines over three screens of
// scrolling. A question is about one row — who changes this, who reads it — and
// a row and its neighbours fit a screen however large the app is. A click on a
// neighbour puts it in the middle, so the app is walked rather than searched.

/** How many of a list are shown before "Show all": a screenful, not a slice of 90 fields. */
const CUT = 8;
/** The lines as drawn, by the neighbour each one leads to. */
let strands: { near: HTMLElement; path: SVGPathElement }[] = [];

/** `items`, cut to a screenful unless the list under `key` was opened, and the button that opens it. */
function cut<T>(key: string, items: T[], keep: (item: T) => boolean = () => false): { shown: T[]; more: Node[] } {
  // Two over the cut are shown rather than hidden behind a button of the same height.
  if (items.length <= CUT + 2) return { shown: items, more: [] };
  const whole = expanded.has(key);
  const toggle = button('more', () => {
    if (whole) expanded.delete(key);
    else expanded.add(key);
    drawCard();
  }, whole ? 'Show fewer' : `Show all ${items.length}`);
  return { shown: whole ? items : items.filter((item, i) => i < CUT || keep(item)), more: [toggle] };
}

function drawCard(): void {
  const into = byId('card');
  strands = [];
  const at = here();
  const row = at && nodes.get(at.row);
  if (!at || !row) {
    into.replaceChildren(make('p', 'empty', 'Nothing to show yet: add a screen or a slice from the FRX panel.'));
    speak(null);
    return;
  }
  const items = sections(row).flatMap((s) => s.items);
  const chosen = items.find((item) => item.id === at.item);
  // One thing chosen on the card leaves only the rows it relates to.
  const { left, right } = around(row.id, chosen?.of);

  const centre = make('article', 'middle k-' + row.kind, headOf(row));
  for (const s of sections(row)) centre.append(...sectionEl(row, s, chosen));

  const grid = make('div', 'around');
  const lines = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  lines.setAttribute('class', 'lines');
  grid.append(
    make('div', 'side left', ...left.flatMap((g) => groupEl(row, g))),
    centre,
    make('div', 'side right', ...right.flatMap((g) => groupEl(row, g))),
    lines,
  );
  into.replaceChildren(grid);
  listenOnCard(grid, row, items);
  drawStrands();
  light(null, row, items);
}

/** The middle row's name, what it is, and the way to its source. */
function headOf(row: PictureNode): HTMLElement {
  const title = make('h1', '', named(row.title));
  title.title = row.name ?? row.title;
  const head = make('header', '', make('span', 'dot'), title);
  if (row.file) {
    const source = button('quiet source', () => open(row), '↗');
    source.title = 'Open source';
    source.setAttribute('aria-label', `Open the source of ${row.title}`);
    head.append(source);
  }
  const kind = KIND_WORD[row.kind] ?? row.kind;
  return make('div', 'head', head,
    make('p', 'sub', row.subtitle && row.subtitle !== row.kind ? `${kind} · ` : kind,
      row.subtitle !== row.kind ? named(row.subtitle) : ''));
}

function sectionEl(row: PictureNode, section: Section, chosen: Item | undefined): Node[] {
  const { shown, more } = cut(row.id + section.title, section.items, (item) => item === chosen);
  const list = make('ul', 'items');
  for (const item of shown) {
    const el = button('item', () => go({ row: row.id, item: item === chosen ? undefined : item.id }),
      iconEl(item.icon), make('span', 'name', named(item.title)));
    el.dataset.item = item.id;
    el.title = item.node.name ?? item.title;
    el.setAttribute('aria-pressed', String(item === chosen));
    const note = item.note || (item.count ? String(item.count) : '');
    if (note) el.append(make('span', 'note', named(note)));
    if (item.count) el.title += `\n${item.icon === 'action' ? 'dispatched' : 'read'} by ${item.count}`;
    list.append(make('li', '', el));
  }
  return [make('h2', '', section.title, make('span', 'n', String(section.items.length))), list, ...more];
}

function groupEl(row: PictureNode, group: Group): Node[] {
  const { shown, more } = cut(row.id + group.title, group.rows);
  const list = make('ul', 'rows');
  for (const near of shown) {
    const el = button('near k-' + near.row.kind + ' ' + group.effect, () => go({ row: near.row.id }),
      make('span', 'dot'), make('span', 'name', named(near.row.title)),
      make('span', 'sub', ...what(row, near)));
    el.dataset.id = near.row.id;
    el.title = near.row.name ?? near.row.title;
    if (near.links.some((r) => r.kind === 'restores')) el.classList.add('restores');
    list.append(make('li', '', el));
  }
  return [make('h2', group.effect, group.title, make('span', 'n', String(group.rows.length))), list, ...more];
}

/** What a neighbour has to do with the middle row, short: names while they are few, then how many. */
function what(row: PictureNode, near: Neighbour): (Node | string)[] {
  const kind = KIND_WORD[near.row.kind] ?? near.row.kind;
  if (near.links.some((r) => r.kind === 'restores')) return [`${kind} · restores it on start`];
  // What each name is, to count them by when there are too many to list.
  const nouns = new Map<string, string>();
  for (const r of near.links) {
    if (r.kind === 'builds') continue;
    if (r.kind === 'navigates') {
      if (r.via) nouns.set(r.via, 'way');
      continue;
    }
    const object = objectOf(r, row.kind === 'substate' ? row.title : near.row.title);
    nouns.set(typeof object === 'string' ? object : object.text,
      r.kind === 'dispatches' || r.kind === 'waitsFor' ? 'action' : 'field');
  }
  if (!nouns.size) return [kind];
  const said = nouns.size > 3
    ? [...Map.groupBy(nouns.values(), (noun) => noun)].map(([noun, all]) => plural(all.length, noun))
    : [...nouns.keys()].map(whole);
  return [`${kind} · `, ...said.flatMap((n, i) => [i ? ', ' : '', n])];
}

/** Light what is under the pointer and what it touches, and say it; null lets go. */
function light(on: { near?: string; item?: Item } | null, row: PictureNode, items: Item[]): void {
  const grid = document.querySelector('#card .around');
  if (!grid) return;
  const far = on?.item ? reached(row, on.item) : new Set(on?.near ? [on.near] : []);
  const links = (linksAt.get(row.id) ?? []).filter(
    (r) => on?.near !== undefined && (rowIdOf(r.from) === on.near || rowIdOf(r.to) === on.near),
  );
  const held = new Set(on?.item ? [on.item.id] : items.filter((item) => links.some(item.of)).map((item) => item.id));
  grid.classList.toggle('focusing', on !== null);
  for (const el of grid.querySelectorAll<HTMLElement>('.near')) el.classList.toggle('lit', far.has(el.dataset.id!));
  for (const el of grid.querySelectorAll<HTMLElement>('.item')) el.classList.toggle('lit', held.has(el.dataset.item!));
  for (const { near, path } of strands) path.classList.toggle('lit', far.has(near.dataset.id!));

  const chosen = items.find((item) => item.id === here()?.item);
  if (on?.item) speak({ parts: aboutItem(on.item), source: on.item.node });
  else if (on?.near) speak({ parts: aboutPair(row, { row: nodes.get(on.near)!, links }), source: nodes.get(on.near) });
  else if (chosen) speak({ parts: aboutItem(chosen), source: chosen.node });
  else speak({ parts: ['Point at anything to see what it does; click it to follow it.'], source: row });
}

function listenOnCard(grid: HTMLElement, row: PictureNode, items: Item[]): void {
  const on = (target: EventTarget | null) => {
    const el = target instanceof Element ? target.closest<HTMLElement>('.near, .item') : null;
    if (!el) return light(null, row, items);
    if (el.dataset.id) light({ near: el.dataset.id }, row, items);
    else light({ item: items.find((item) => item.id === el.dataset.item) }, row, items);
  };
  // By the keyboard as by the pointer: the rows are buttons, and Tab walks them.
  grid.addEventListener('mouseover', (event) => on(event.target));
  grid.addEventListener('focusin', (event) => on(event.target));
  grid.addEventListener('mouseleave', () => on(null));
}

/**
 * Draw the lines from the middle row to its neighbours.
 *
 * Measured once and written once, off the layout the browser has settled. Each
 * side's lines leave the card spread along its edge in the order of the rows
 * they lead to, so none crosses another.
 */
function drawStrands(): void {
  const grid = document.querySelector<HTMLElement>('#card .around');
  const svg = grid?.querySelector('svg.lines');
  const card = grid?.querySelector('.middle')?.getBoundingClientRect();
  if (!grid || !svg || !card) return;
  // A side that fits the panel is centred on the card; past that its middle is
  // off the screen, and it starts where the card does.
  const sides = [...grid.querySelectorAll('.side')].map((s) => s.scrollHeight);
  grid.classList.toggle('tall', Math.max(card.height, ...sides) > window.innerHeight * 0.75);

  const board = grid.getBoundingClientRect();
  const middle = grid.querySelector('.middle')!.getBoundingClientRect();
  strands = [];
  for (const side of ['left', 'right'] as const) {
    const rows = [...grid.querySelectorAll<HTMLElement>(`.side.${side} .near`)];
    const rects = rows.map((el) => el.getBoundingClientRect());
    const span = Math.min(middle.height - 32, (rows.length - 1) * 22);
    const centre = rects.reduce((sum, r) => sum + r.top + r.height / 2, 0) / (rects.length || 1);
    const top = Math.max(middle.top + 16, Math.min(centre - span / 2, middle.bottom - 16 - span));
    rows.forEach((near, i) => {
      const x1 = (side === 'left' ? middle.left : middle.right) - board.left;
      const y1 = top + (rows.length > 1 ? (span * i) / (rows.length - 1) : 0) - board.top;
      const x2 = (side === 'left' ? rects[i].right : rects[i].left) - board.left;
      const y2 = rects[i].top + rects[i].height / 2 - board.top;
      const bend = (x2 - x1) / 2;
      const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
      path.setAttribute('d', `M ${x1} ${y1} C ${x1 + bend} ${y1}, ${x2 - bend} ${y2}, ${x2} ${y2}`);
      path.setAttribute('class', 'strand ' + near.className.replace(/^near /, ''));
      strands.push({ near, path });
    });
  }
  svg.replaceChildren(...strands.map((s) => s.path));
}
