// FRX Map — the page's entry: draws the picture `src/map/picture.ts` folded out
// of the wiring graph, handed over in the `#picture` JSON block, and redraws it
// when the editor sends a newer one or the panel is resized. Loaded after the
// scripts it calls into (see state.ts).

/** The board of *All* is built when it is looked at, and again once the picture is newer. */
let boardOf: Drawable | null = null;

/**
 * Draw [next] into the page as it stands.
 *
 * How the page refreshes. It used to be reloaded whole for every change the
 * editor saw — a new document, so the scroll went back to the top, every
 * open list closed, and the page flashed while it loaded, on each save of a
 * reducer body. Drawn in place, where the reader stands stays: the way here, the
 * folds, the open lists, the scroll — unless the row itself is gone.
 */
function render(next: Drawable): void {
  data = next;
  nodes.clear();
  builderOf.clear();
  sliceOf.clear();
  index(data.actors.concat(data.state), null);
  relate();
  indexNames();
  trail = trail.filter((p) => nodes.has(p.row));
  if (!trail.length) {
    const start = startRow();
    if (start) trail = [{ row: start.id }];
  }
  stand();
}

/**
 * Where a reader who asked for nothing stands: on the screen with most to it, or
 * the slice, in an app whose screens relate to nothing yet.
 */
function startRow(): PictureNode | undefined {
  const most = (kind: NodeKind) =>
    [...nodes.values()]
      .filter((n) => n.kind === kind && linksAt.has(n.id))
      .sort((a, b) => linksAt.get(b.id)!.length - linksAt.get(a.id)!.length)[0];
  return most('page') ?? most('substate') ?? data.state[0] ?? data.actors[0];
}

/** The reader is somewhere new, or the app is: keep it, draw it, and read what it needs. */
function stand(): void {
  remember();
  view();
  ask();
}

/**
 * Have the editor read what *Navigation* or *Flow* shows.
 *
 * Asked again each time either is looked at, with what was read before on the
 * screen meanwhile: an edit can change a condition or an order the graph does not
 * carry, and then no newer picture comes to say so.
 */
function ask(): void {
  const at = here()?.row;
  if (tab === 'navigation') post({ type: 'routes' });
  else if (tab === 'flow' && at?.startsWith('page:')) post({ type: 'flow', page: at.slice('page:'.length) });
}

/** Show the view the reader is in, and draw it. */
function view(): void {
  const shown = tab === 'state' ? (all ? 'every' : 'card') : tab;
  for (const id of ['card', 'every', 'navigation', 'flow']) byId(id).hidden = id !== shown;
  for (const el of document.querySelectorAll<HTMLElement>('[data-tab]')) {
    el.setAttribute('aria-selected', String(el.dataset.tab === tab));
  }
  if (tab !== 'navigation') broughtTo = null;
  byId('all').hidden = tab !== 'state';
  byId('all').setAttribute('aria-pressed', String(all));
  drawTrail();
  if (shown === 'card') drawCard();
  else if (shown === 'navigation') drawRoutes();
  else if (shown === 'flow') drawFlow();
  else drawEvery();
}

/** *All*: the two columns with every row and every line. */
function drawEvery(): void {
  if (boardOf !== data) {
    boardOf = data;
    boxes.clear();
    fill('actors', data.actors);
    fill('state', data.state);
    fit();
    showGaps();
    const known = new Set(nodes.keys());
    seen = (id) => known.has(id);
  }
  if (focused !== null && !nodes.has(focused)) focused = null;
  draw();
}

/** Stand on [place]: its row in the middle, with one thing on it chosen when it names one. */
function go(place: Place): void {
  const at = here();
  const next: Place = place.item ? { row: place.row, item: place.item } : { row: place.row };
  if (at?.row === place.row) trail[trail.length - 1] = next;
  else trail = [...trail, next].slice(-30);
  all = false;
  stand();
  if (at?.row !== place.row) window.scrollTo?.({ top: 0 });
}

/** Back to the row before this one. */
function back(): void {
  if (trail.length < 2) return;
  trail = trail.slice(0, -1);
  stand();
}

/** The way here: the last few rows, each a way back to it, and what is chosen on the last. */
function drawTrail(): void {
  (byId('back') as HTMLButtonElement).disabled = trail.length < 2;
  const from = Math.max(0, trail.length - 4);
  const crumbs: HTMLElement[] = trail.slice(from).map((p, i) => {
    const title = nodes.get(p.row)!.title;
    const last = from + i === trail.length - 1;
    const el = button('crumb', () => {
      trail = [...trail.slice(0, from + i), { row: p.row }];
      all = false;
      stand();
    }, title);
    el.title = title;
    if (last) el.setAttribute('aria-current', 'true');
    return make('li', '', el);
  });
  // A thing chosen on the card is one step further in, and its row the way out.
  const row = here() && nodes.get(here()!.row);
  const chosen = row && sections(row).flatMap((s) => s.items).find((item) => item.id === here()!.item);
  if (chosen && tab === 'state') {
    crumbs.at(-1)!.querySelector('button')!.removeAttribute('aria-current');
    const el = make('span', 'crumb', chosen.title);
    el.title = chosen.title;
    el.setAttribute('aria-current', 'true');
    crumbs.push(make('li', '', el));
  }
  byId('trail').replaceChildren(...(from ? [make('li', 'hint', '…')] : []), ...(all && tab === 'state' ? [] : crumbs));

  const lines: Record<string, [string, string][]> = {
    state: [['changes', 'changes'], ['', 'reads'], ...(all
      ? ([['navigates', 'leads to'], ['builds', 'also built by']] as [string, string][])
      : ([['other', 'leads to, builds']] as [string, string][]))],
    navigation: [['', 'opens'], ['navigates', 'goes back']],
    flow: [],
  };
  byId('legend').replaceChildren(
    ...lines[tab].map(([cls, text]) => make('span', '', make('span', 'line ' + cls), text)),
    ...(all && tab === 'state' ? [make('span', '', 'indented = built by')] : []));
}

/** What *Open source* opens: whatever the line beside it is about. */
let spoken: PictureNode | undefined;

/** Say [what] at the foot of the page; its names lead where they name. */
function speak(what: { parts: Part[]; source?: PictureNode } | null): void {
  byId('says').replaceChildren(
    ...(what?.parts ?? []).map((part, i) => {
      if (typeof part === 'string') return document.createTextNode(part);
      const to = part.to;
      if (to) return button('link', () => go(to), named(part.text));
      return make(i ? 'span' : 'strong', '', named(part.text));
    }));
  spoken = what?.source;
  byId('source').hidden = !spoken?.file;
}

listenOnBoard();
listenOnFind();
render(data);

// Once per frame: a drag of the panel's edge fires far more often than that, and
// each draw lays the page out.
let resizing = 0;
window.addEventListener('resize', () => {
  cancelAnimationFrame(resizing);
  resizing = requestAnimationFrame(() => {
    if (tab === 'state' && !all) drawStrands();
    else if (tab !== 'flow') view();
  });
});
window.addEventListener('message', (event: MessageEvent<EditorMessage>) => {
  const said = event.data;
  if (said?.type === 'picture') render(said.picture);
  else if (said?.type === 'show') {
    if (said.tab) tab = said.tab;
    if (said.id && nodes.has(said.id)) go({ row: said.id });
    else stand();
  } else if (said?.type === 'routes') {
    // The same answer again is not drawn again: the reader may be half way down it.
    const news = JSON.stringify(routes) !== JSON.stringify(said.routes);
    routes = said.routes;
    if (news && tab === 'navigation') view();
  } else if (said?.type === 'flow') {
    const news = JSON.stringify(flows.get(said.page)) !== JSON.stringify(said.flow);
    flows.set(said.page, said.flow);
    if (news && tab === 'flow') view();
  }
});
document.addEventListener('keydown', (event) => {
  if (event.key === 'ArrowLeft' && event.altKey) back();
  else if (event.key === 'Escape' && here()?.item) go({ row: here()!.row });
  else if (event.key === 'f' && (event.ctrlKey || event.metaKey)) byId('find').focus();
  else if (event.key === '/' && !(event.target instanceof HTMLInputElement)) byId('find').focus();
  else return;
  event.preventDefault();
});
for (const el of document.querySelectorAll<HTMLElement>('[data-tab]')) {
  el.addEventListener('click', () => {
    tab = el.dataset.tab as Tab;
    stand();
  });
}
byId('all').addEventListener('click', () => {
  all = !all;
  stand();
});
byId('back').addEventListener('click', back);
byId('source').addEventListener('click', () => open(spoken));
byId('refresh').addEventListener('click', () => {
  post({ type: 'refresh' });
  ask();
});
