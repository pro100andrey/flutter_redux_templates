// FRX Map — *Flow*: what happens on one screen, step by step. Each thing a user
// can do, what it dispatches, and what that writes, dispatches and opens in turn.

type Flow = import('./picture').Flow;
type FlowStep = import('./picture').FlowStep;

/** Each screen's flow as last read; none until the editor has answered, null when frx could not say. */
const flows = new Map<string, Flow | null>();

function drawFlow(): void {
  const into = byId('flow');
  const at = here()?.row;
  if (!at?.startsWith('page:')) return chooseScreen(into, at);
  const page = at.slice('page:'.length);
  const flow = flows.get(page);
  const row = nodes.get(at);
  if (row) speak({ parts: aboutRow(row), source: row });
  if (!flow) {
    into.replaceChildren(make('p', 'empty',
      flow === undefined ? 'Reading…' : `frx could not read what happens on ${page}. The FRX output says why.`));
    return;
  }
  const head = make('div', 'head',
    make('h1', '', named(page)), make('p', 'sub', plural(flow.useCases.length, 'thing') + ' a user can do here'));
  const parts: Node[] = [];
  // A screen made of regions says which one: eight of them have an `onOpen` each.
  for (const [owner, cases] of Map.groupBy(flow.useCases, (u) => u.owner ?? '')) {
    const list = make('ol', 'cases');
    for (const u of cases) {
      list.append(make('li', 'case',
        make('span', 'trigger', named(u.label)),
        make('ul', 'steps', ...once(u.steps).map((s) => stepEl(s, flow, [])))));
    }
    if (owner) {
      parts.push(make('h2', 'own', named(owner.replace(/Connector$/, '')), make('span', 'n', String(cases.length))));
    }
    parts.push(list);
  }
  const missing = (flow.untraced ?? []).map((u) => `${u.count} in ${u.connectorClass}`);
  if (missing.length) {
    parts.push(make('p', 'hint', '⚠ Dispatches frx could not tie to anything a user does: ', named(missing.join(', ')), '.'));
  }
  into.replaceChildren(head, ...parts, button('link', () => post({ type: 'diagram', page }), 'Open as a diagram'));
}

/** Flow is about a screen: the ones the row the reader stands on is related to, then the rest. */
function chooseScreen(into: HTMLElement, at: string | undefined): void {
  const screens = [...nodes.values()].filter((n) => n.kind === 'page');
  const near = new Set((at ? (linksAt.get(at) ?? []) : []).flatMap((r) => [rowIdOf(r.from), rowIdOf(r.to)]));
  screens.sort((a, b) => Number(near.has(b.id)) - Number(near.has(a.id)) || a.title.localeCompare(b.title));
  const list = make('div', 'loose', ...screens.map((n) => {
    const el = button('stop k-page', () => go({ row: n.id }),
      make('span', 'dot'), make('span', 'name', named(n.title)), make('span', 'path', named(n.subtitle)),
      ...(near.has(n.id) ? [make('span', 'sub', `related to ${nodes.get(at!)!.title}`)] : []));
    el.title = n.title;
    return el;
  }));
  into.replaceChildren(
    make('p', 'hint', screens.length ? 'Flow is about a screen. Pick one:' : 'No screens yet: add one from the FRX panel.'), list);
  speak(null);
}

/** One dispatch and, under it, what the action does; `above` is what it was reached through. */
function stepEl(step: FlowStep, flow: Flow, above: string[]): HTMLElement {
  const el = make('li', 'step');
  if (step.condition) el.append(make('span', 'when', 'when ', make('code', '', named(step.condition))));
  if (step.route || /^GoAction\b/.test(step.target)) {
    const screen = step.route && [...nodes.values()].find((n) => n.kind === 'page' && n.route === step.route);
    const text = step.route ? step.route.replace(/Route$/, '') : 'the screen before';
    el.append(make('span', 'verb', step.route ? 'opens ' : 'goes back to '),
      screen ? button('name link', () => go({ row: screen.id }), named(screen.title)) : make('span', 'name', named(text)));
    return el;
  }
  const key = step.action ?? step.target;
  const action = flow.actions[key];
  const short = step.target.replace(/^([A-Z])(\w*?)Action(?=\.|$)/, (_, a, b) => a.toLowerCase() + b);
  if (step.opaque) {
    el.append(make('span', 'verb', 'dispatches the value of '), make('code', '', named(short)));
    return el;
  }
  const cls = action?.class ?? step.target.split('.')[0];
  const alike = [...nodes.values()].filter((n) => n.kind === 'action' && (n.name ?? n.title) === cls);
  const node = action ? alike.find((n) => n.file === action.file) : alike.length === 1 ? alike[0] : undefined;
  const title = node || action?.file
    ? button('name link', () => (node ? choose(node) : open({ file: action!.file! })), named(short))
    : make('span', 'name', named(short));
  title.title = cls;
  el.append(iconEl('action'), title);
  if (!action) {
    // The flow stops one dispatch in; what this one writes, the graph still says.
    const writes = node ? linksAt.get(rowIdOf(node.id))!.filter((r) => r.from === node.id && r.kind === 'writes') : [];
    if (writes.length) el.append(writesEl(writes.map((r) => r.via)));
    return el;
  }
  const how = [
    step.kind === 'dispatchAndWait' || step.awaited ? 'waited for' : null,
    action.isAsync ? 'async' : null,
    ...action.mixins,
    action.throwsUserException ? 'may show an error' : null,
  ].filter(Boolean);
  if (how.length) el.append(make('span', 'sub', named(how.join(' · '))));
  if (action.writes) el.append(writesEl(action.writes.split(', ')));
  // An action that comes back to itself is named once more and not opened again.
  if (action.dispatches.length && !above.includes(key)) {
    el.append(make('ul', 'steps', ...once(action.dispatches).map((s) => stepEl(s, flow, [...above, key]))));
  }
  return el;
}

/** `steps`, each once: a callback that dispatches one thing from two branches does one thing. */
const once = (steps: FlowStep[]): FlowStep[] =>
  [...new Map(steps.map((s) => [JSON.stringify({ ...s, trigger: undefined }), s])).values()];

/** The fields an action writes — the first few, when it is a read that fills a whole slice. */
function writesEl(fields: string[]): HTMLElement {
  const list = (from: string[]) => from.flatMap((f, i) => [i ? ', ' : '', whole(f)]);
  const code = make('code', '', ...list(fields.length > CUT ? fields.slice(0, CUT - 2) : fields));
  const el = make('span', 'writes', 'writes ', code);
  if (fields.length > CUT) {
    const more = button('more', () => {
      code.replaceChildren(...list(fields));
      more.remove();
    }, `and ${fields.length - CUT + 2} more`);
    el.append(' ', more);
  }
  return el;
}

/** Stand on an action in *State*, which is where what is around it is drawn. */
function choose(action: PictureNode): void {
  tab = 'state';
  go({ row: rowIdOf(action.id), item: action.id });
}
