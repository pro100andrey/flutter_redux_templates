// FRX Map — *Navigation*: the screens, and the hops between them.
//
// Read each time it is looked at, from `frx flow --routes --json`, which knows
// more of a hop than the graph does: the way it is made, the condition it is
// under, and a way back that names no screen.

type Routes = import('./picture').Routes;
type RoutePage = import('./picture').RoutePage;
type RouteHop = import('./picture').RouteHop;

/** The hops as last read; undefined until the editor has answered, null when frx could not say. */
let routes: Routes | null | undefined;
/** The screen last scrolled to: done once for each, not again on every redraw. */
let broughtTo: string | null = null;

/** A hop back: `pop` and its kin, which leave a screen rather than open one. */
const isBack = (h: RouteHop): boolean => /pop|back|maybePop/i.test(h.method);

function drawRoutes(): void {
  const into = byId('navigation');
  if (!routes) {
    into.replaceChildren(make('p', 'empty',
      routes === undefined ? 'Reading…' : 'frx could not read the screens. The FRX output says why.'));
    speak(null);
    return;
  }
  const { pages, edges } = routes;
  if (!pages.length) {
    into.replaceChildren(make('p', 'empty', 'No screens yet: add one from the FRX panel.'));
    speak(null);
    return;
  }
  const known = new Set(pages.map((p) => p.page));
  const hops = edges.filter((h) => h.to !== undefined && h.to !== h.from && known.has(h.to) && known.has(h.from));
  const joined = new Set(hops.flatMap((h) => [h.from, h.to!]));
  const byName = new Map(pages.map((p) => [p.page, p]));

  const map = make('div', 'stops');
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  for (const layer of layersOf(pages.filter((p) => joined.has(p.page)), hops)) {
    map.append(make('div', 'layer', ...layer.map((name) => stopEl(byName.get(name)!, edges))));
  }
  map.append(svg);
  const loose = pages.filter((p) => !joined.has(p.page));
  into.replaceChildren(
    ...(joined.size ? [make('div', 'scroll', map)] : []),
    ...(loose.length
      ? [
          make('h2', '', joined.size ? 'No hop to or from' : 'Screens', make('span', 'n', String(loose.length))),
          // An app of one screen has nowhere to go, and nothing to explain.
          ...(pages.length > 1
            ? [make('p', 'hint', 'Reached by the guard, a link from outside, or a way frx does not follow.')]
            : []),
          make('div', 'loose', ...loose.map((p) => stopEl(p, edges))),
        ]
      : []),
    button('link', () => post({ type: 'diagram' }), 'Open as a diagram'),
  );
  if (joined.size) drawHops(map, svg, hops);

  const on = (target: EventTarget | null) => {
    const name = target instanceof Element ? target.closest<HTMLElement>('.stop')?.dataset.page : undefined;
    lightStop(name ?? null, edges);
  };
  into.onmouseover = (event) => on(event.target);
  into.onmouseleave = () => on(null);
  map.addEventListener('focusin', (event) => on(event.target));
  lightStop(null, edges);
  const at = into.querySelector('.stop.at');
  if (at && broughtTo !== here()!.row) {
    broughtTo = here()!.row;
    at.scrollIntoView?.({ block: 'center', inline: 'center' });
  }
}

/**
 * The screens in columns, each one hop further than the column before it.
 *
 * From the screen the app opens on, when hops leave it; then from whatever that
 * does not reach. Only the ways forward count: a way back would pull a screen in
 * front of the one that opened it.
 */
function layersOf(pages: RoutePage[], hops: RouteHop[]): string[][] {
  const forward = hops.filter((h) => !isBack(h));
  const next = Map.groupBy(forward, (h) => h.from);
  const entered = new Set(forward.map((h) => h.to!));
  const depth = new Map<string, number>();
  const roots = [...pages].sort(
    (a, b) => Number(!!b.initial) - Number(!!a.initial) || Number(entered.has(a.page)) - Number(entered.has(b.page)),
  );
  for (const root of roots) {
    if (depth.has(root.page)) continue;
    depth.set(root.page, 0);
    const queue = [root.page];
    for (let at = queue.shift(); at !== undefined; at = queue.shift()) {
      for (const h of next.get(at) ?? []) {
        if (depth.has(h.to!)) continue;
        depth.set(h.to!, depth.get(at)! + 1);
        queue.push(h.to!);
      }
    }
  }
  const layers: string[][] = [];
  for (const [name, d] of depth) (layers[d] ??= []).push(name);
  // Each column in the order of the rows that lead into it, so its lines run level.
  for (let i = 1; i < layers.length; i++) {
    const before = new Map(layers[i - 1].map((name, at) => [name, at]));
    const from = (name: string) => {
      const at = hops.flatMap((h) => (h.to === name && before.has(h.from) ? [before.get(h.from)!] : []));
      return at.length ? at.reduce((a, b) => a + b, 0) / at.length : layers[i - 1].length;
    };
    layers[i].sort((a, b) => from(a) - from(b));
  }
  return layers;
}

function stopEl(page: RoutePage, edges: RouteHop[]): HTMLElement {
  const back = edges.some((h) => h.from === page.page && h.to === undefined);
  const tags = [page.initial && 'opens first', page.public && 'public', back && 'goes back'].filter(Boolean);
  const el = button('stop k-page', () => go({ row: 'page:' + page.page }),
    make('span', 'dot'), make('span', 'name', named(page.page)),
    ...(page.path ? [make('span', 'path', named(page.path))] : []),
    ...(tags.length ? [make('span', 'sub', tags.join(' · '))] : []));
  el.dataset.page = page.page;
  el.title = [page.page, page.path].filter(Boolean).join('\n');
  return el;
}

/** Where along its box each line ends: spread along the side, in the order of the far ends. */
function drawHops(map: HTMLElement, svg: SVGSVGElement, hops: RouteHop[]): void {
  const board = map.getBoundingClientRect();
  const boxOf = new Map(
    [...map.querySelectorAll<HTMLElement>('.stop')].map((el) => [el.dataset.page!, el.getBoundingClientRect()]),
  );
  // One line each way between two screens, however many callbacks make the hop.
  const lines = [...Map.groupBy(hops, (h) => h.from + '\n' + h.to)].map(([, same]) => {
    const a = boxOf.get(same[0].from)!, b = boxOf.get(same[0].to!)!;
    const ahead = b.left > a.right, behind = b.right < a.left;
    return {
      from: same[0].from, to: same[0].to!, same, a, b,
      out: behind ? 'left' : 'right', in: ahead ? 'left' : 'right',
      back: same.every(isBack),
    } as const;
  });
  const ends = new Map<string, { line: number; far: number }[]>();
  lines.forEach((l, line) => {
    pushInto(ends, l.from + '\n' + l.out, { line, far: l.b.top });
    pushInto(ends, l.to + '\n' + l.in, { line, far: l.a.top });
  });
  const yOf = (name: string, side: string, line: number, box: DOMRect): number => {
    const at = ends.get(name + '\n' + side)!.sort((x, y) => x.far - y.far || x.line - y.line);
    const step = at.length > 1 ? Math.min(12, (box.height - 12) / (at.length - 1)) : 0;
    const slot = at.findIndex((e) => e.line === line);
    return box.top - board.top + box.height / 2 + (slot - (at.length - 1) / 2) * step;
  };
  const paths = lines.flatMap((l, i) => {
    const x1 = l.a[l.out] - board.left, x2 = l.b[l.in] - board.left;
    const y1 = yOf(l.from, l.out, i, l.a), y2 = yOf(l.to, l.in, i, l.b);
    const same = l.out === l.in;
    const reach = same ? Math.min(56, 24 + Math.abs(y2 - y1) * 0.2) : (x2 - x1) / 2;
    const into = l.in === 'left' ? -7 : 7;
    const draw = (d: string, cls: string) => {
      const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
      path.setAttribute('d', d);
      path.setAttribute('class', 'hop ' + cls);
      path.dataset.from = l.from;
      path.dataset.to = l.to;
      return path;
    };
    const curve = same
      ? `M ${x1} ${y1} C ${x1 + reach} ${y1}, ${x2 + reach} ${y2}, ${x2} ${y2}`
      : `M ${x1} ${y1} C ${x1 + reach} ${y1}, ${x2 - reach} ${y2}, ${x2} ${y2}`;
    return [
      draw(curve, l.back ? 'back' : ''),
      draw(`M ${x2 + into} ${y2 - 4} L ${x2} ${y2} L ${x2 + into} ${y2 + 4}`, 'head'),
    ];
  });
  svg.replaceChildren(...paths);
}

/**
 * Light a screen, its hops and the screens across them, and say them.
 *
 * With nothing under the pointer it is the one the reader stands on, and then
 * nothing else is dimmed: the map is there to be read whole.
 */
function lightStop(name: string | null, edges: RouteHop[]): void {
  const at = here()?.row;
  const standing = at?.startsWith('page:') ? at.slice('page:'.length) : null;
  const on = name ?? standing;
  const mine = edges.filter((h) => h.from === on || h.to === on);
  const lit = new Set([on, ...mine.flatMap((h) => [h.from, h.to])]);
  const view = byId('navigation');
  view.classList.toggle('focusing', name !== null && mine.length > 0);
  for (const el of view.querySelectorAll<HTMLElement>('.stop')) {
    el.classList.toggle('lit', lit.has(el.dataset.page!));
    el.classList.toggle('at', el.dataset.page === standing);
  }
  for (const path of view.querySelectorAll<SVGPathElement>('.hop')) {
    path.classList.toggle('lit', path.dataset.from === on || path.dataset.to === on);
  }
  if (!on) return speak({ parts: ['Point at a screen to see where it leads; click it to stand on it.'] });
  const hop = (far: string | undefined, h: RouteHop): Part => {
    const why = [h.via, h.condition && `when ${h.condition}`].filter(Boolean).join(', ');
    const text = (far ?? 'the screen before') + (why ? ` (${why})` : '');
    return far === undefined ? { text } : { text, to: { row: 'page:' + far } };
  };
  const told = sentence({ text: on }, [
    said('opens', mine.filter((h) => h.from === on && !isBack(h)).map((h) => hop(h.to, h))),
    said('goes back to', mine.filter((h) => h.from === on && isBack(h)).map((h) => hop(h.to, h))),
    said('opened from', mine.filter((h) => h.to === on && !isBack(h)).map((h) => hop(h.from, h))),
    said('returned to from', mine.filter((h) => h.to === on && isBack(h)).map((h) => hop(h.from, h))),
  ]);
  speak({
    parts: mine.length ? told : [...told, ': frx found no hop to it or from it'],
    source: nodes.get('page:' + on),
  });
}
