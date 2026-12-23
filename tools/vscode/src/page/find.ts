// FRX Map — the search: any screen, slice, connector, action or field by any part
// of its name, or by the first letters of its words.

interface Entry {
  place: Place;
  title: string;
  /** What it is and where: `action · session`. */
  note: string;
  kind: NodeKind;
  icon?: Icon;
  /** The names it answers to, lower-cased, and the first letters of its words. */
  words: string[];
  initials: string;
}
let entries: Entry[] = [];
/** How many are offered; the rest are one more letter away. */
const OFFERED = 12;

/** Index what can be found: every row, and what is on each slice's card. */
function indexNames(): void {
  const entry = (place: Place, title: string, name: string | undefined, note: string, kind: NodeKind, icon?: Icon): Entry => ({
    place, title, note, kind, icon,
    words: [title, name ?? ''].map((w) => w.toLowerCase()),
    initials: (title[0] + title.slice(1).replace(/[^A-Z]/g, '')).toLowerCase(),
  });
  entries = [];
  const visit = (n: PictureNode): void => {
    entries.push(entry({ row: n.id }, n.title, n.name, KIND_WORD[n.kind] ?? n.kind, n.kind));
    if (n.kind === 'substate') {
      for (const s of held(n)) {
        const noun = s.title === 'Actions' ? 'action' : s.title === 'Fields' ? 'field' : 'computed';
        for (const item of s.items) {
          entries.push(entry({ row: n.id, item: item.id }, item.title, item.node.name, `${noun} · ${n.title}`,
            item.node.kind, item.icon));
        }
      }
    }
    n.built.forEach(visit);
  };
  data.state.forEach(visit);
  data.actors.forEach(visit);
}

/** How well `e` answers `query`; the lower the better, null when it does not. */
function rank(e: Entry, query: string): number | null {
  const [title, name] = e.words;
  const part = e.place.item ? 0.5 : 0;
  if (title === query) return part;
  if (title.startsWith(query)) return 1 + part;
  if (query.length > 1 && e.initials.startsWith(query)) return 2 + part;
  if (title.includes(query)) return 3 + part;
  return name.includes(query) ? 4 + part : null;
}

function found(query: string): Entry[] {
  const q = query.trim().toLowerCase().replace(/\s+/g, '');
  if (!q) return [];
  return entries
    .map((e) => ({ e, at: rank(e, q) }))
    .filter((x) => x.at !== null)
    .sort((a, b) => a.at! - b.at! || a.e.title.length - b.e.title.length || a.e.title.localeCompare(b.e.title))
    .map((x) => x.e);
}

function listenOnFind(): void {
  const input = byId('find') as HTMLInputElement;
  const list = byId('found');
  let offered: Entry[] = [];
  let at = 0;
  const close = () => {
    list.hidden = true;
    input.setAttribute('aria-expanded', 'false');
    input.removeAttribute('aria-activedescendant');
  };
  const pick = (e: Entry | undefined) => {
    if (!e) return;
    input.value = '';
    close();
    input.blur();
    // A slice has no place among the screens, nor steps of its own.
    if (tab !== 'state' && e.kind !== 'page') tab = 'state';
    go(e.place);
  };
  const mark = (next: number) => {
    at = Math.max(0, Math.min(next, offered.length - 1));
    list.querySelectorAll('[role=option]').forEach((el, i) => el.setAttribute('aria-selected', String(i === at)));
    if (!offered.length) return;
    input.setAttribute('aria-activedescendant', `found-${at}`);
    list.children[at].scrollIntoView?.({ block: 'nearest' });
  };
  const offer = () => {
    const every = found(input.value);
    offered = every.slice(0, OFFERED);
    list.replaceChildren(...offered.map((e, i) => {
      const li = make('li', 'k-' + e.kind,
        e.icon ? iconEl(e.icon) : make('span', 'dot'),
        make('span', 'name', named(e.title)), make('span', 'note', named(e.note)));
      li.id = `found-${i}`;
      li.setAttribute('role', 'option');
      li.title = e.title;
      // Before the field loses the focus, which closes the list.
      li.addEventListener('mousedown', (event) => {
        event.preventDefault();
        pick(e);
      });
      return li;
    }));
    if (every.length > offered.length) list.append(make('li', 'hint', `${every.length - offered.length} more: keep typing`));
    if (!every.length) list.append(make('li', 'hint', 'Nothing by that name'));
    list.hidden = !input.value.trim();
    input.setAttribute('aria-expanded', String(!list.hidden));
    mark(0);
  };
  input.addEventListener('input', offer);
  input.addEventListener('focus', offer);
  input.addEventListener('blur', close);
  input.addEventListener('keydown', (event) => {
    if (event.key === 'ArrowDown') mark(at + 1);
    else if (event.key === 'ArrowUp') mark(at - 1);
    else if (event.key === 'Enter') pick(offered[at]);
    else if (event.key === 'Escape') {
      input.value = '';
      input.blur();
    } else return;
    event.preventDefault();
    event.stopPropagation();
  });
}
