// FRX Map — what is related to what: a row's neighbours in groups, what is on
// its card, and any of it as a sentence. Reads the picture and draws nothing.

/** The relations that touch a row, by its id; one between two rows is under both. */
const linksAt = new Map<string, Relation[]>();

/** Index the picture's relations: between rows, inside one, and the nesting. */
function relate(): void {
  linksAt.clear();
  const add = (r: Relation) => {
    const from = rowIdOf(r.from), to = rowIdOf(r.to);
    pushInto(linksAt, from, r);
    if (to !== from) pushInto(linksAt, to, r);
  };
  for (const e of data.edges) e.relations.forEach(add);
  data.inside.forEach(add);
  // The one relation the board says by nesting, so the picture has no line for it.
  for (const [to, from] of builderOf) add({ kind: 'builds', via: '', from, to });
}

/** A row beside the one in the middle, and every relation between the two of one sort. */
interface Neighbour {
  row: PictureNode;
  links: Relation[];
}
interface Group {
  title: string;
  effect: 'changes' | 'reads' | 'other';
  rows: Neighbour[];
}

/**
 * The groups, in the order each side lists them. Left to right is the way things
 * run: on the left what a row takes from, on the right what it reaches — so a
 * slice has those that change it on one side and those that read it on the
 * other, and a screen has what it reads and what it changes.
 */
const LEFT = ['Changed by', 'Reads', 'Waits for', 'Reached from', 'Built by'];
const RIGHT = ['Read by', 'Changes', 'Waited for by', 'Leads to', 'Builds'];

/** Which group a relation puts the other row in; `out` when it runs from the middle. */
function groupOf(kind: EdgeKind, out: boolean): string {
  if (kind === 'navigates') return out ? 'Leads to' : 'Reached from';
  if (kind === 'builds') return out ? 'Builds' : 'Built by';
  if (kind === 'waitsFor') return out ? 'Waits for' : 'Waited for by';
  if (EFFECT[kind] === 'changes') return out ? 'Changes' : 'Changed by';
  return out ? 'Reads' : 'Read by';
}

/** What is beside the row `id`, by side: only what `keep` lets through, when given. */
function around(id: string, keep: (r: Relation) => boolean = () => true): { left: Group[]; right: Group[] } {
  const groups = new Map<string, Map<string, Relation[]>>();
  const effects = new Map<string, Group['effect']>();
  for (const r of linksAt.get(id) ?? []) {
    const from = rowIdOf(r.from), to = rowIdOf(r.to);
    if (from === to || !keep(r)) continue;
    const title = groupOf(r.kind, from === id);
    effects.set(title, EFFECT[r.kind] ?? 'other');
    let rows = groups.get(title);
    if (!rows) groups.set(title, (rows = new Map()));
    pushInto(rows, from === id ? to : from, r);
  }
  const side = (titles: string[]): Group[] =>
    titles.flatMap((title) => {
      const rows = [...(groups.get(title) ?? [])].map(([far, links]) => ({ row: nodes.get(far)!, links }));
      if (!rows.length) return [];
      // The closest first: with forty of them, the first screenful is what is read.
      rows.sort((a, b) => b.links.length - a.links.length || a.row.title.localeCompare(b.row.title));
      return [{ title, effect: effects.get(title)!, rows }];
    });
  return { left: side(LEFT), right: side(RIGHT) };
}

/** One thing on a row's card: an action, a field, a selector. */
interface Item {
  id: string;
  title: string;
  icon: Icon;
  /** On an actor's card, the slice it is of. */
  note: string;
  /** What opening its source opens. */
  node: PictureNode;
  /** How many rows dispatch it, or read it. */
  count: number;
  /**
   * Whether a relation is about it: what sets it off and what comes of it. An
   * action's go on to whoever reads the fields it writes, and a field's back to
   * whoever dispatches what writes it — the loop a change runs, in one look.
   */
  of: (r: Relation) => boolean;
}
interface Section {
  title: string;
  items: Item[];
}

/** What is on the card of `row`: what a slice holds, or what an actor dispatches and reads. */
function sections(row: PictureNode): Section[] {
  const listed = row.kind === 'substate' ? held(row) : used(row);
  return listed.filter((s) => s.items.length);
}

function held(row: PictureNode): Section[] {
  const links = linksAt.get(row.id) ?? [];
  // Counted by row, and not the slice's own: what it does to itself is no caller.
  const rows = (rs: Relation[]) =>
    new Set(rs.map((r) => rowIdOf(r.from)).filter((id) => id !== row.id)).size;
  const writes = links.filter((r) => r.kind === 'writes');
  const item = (n: PictureNode, icon: Item['icon']): Item => {
    const wrote = new Set(writes.filter((r) => r.from === n.id).map((r) => r.via));
    const seen = [...wrote].map((via) => readOf(row, via));
    return {
      id: n.id, title: n.title, icon, note: '', node: n,
      count: rows(links.filter((r) => r.to === n.id)),
      of: (r) => r.from === n.id || r.to === n.id || seen.some((reads) => reads(r)),
    };
  };
  const selectors = new Map(row.owned.filter((o) => o.kind === 'selector').map((o) => [o.title, o]));
  // A field and the selector that hands it over are one thing, as in the panel.
  const fields = (row.fields ?? []).map((field): Item => {
    selectors.delete(field);
    const via = row.title + '.' + field;
    const reads = readOf(row, via);
    const writers = new Set(writes.filter((r) => r.via === via).map((r) => r.from));
    return {
      id: itemFor(via), title: field, icon: 'field', note: '', node: { ...row, title: field },
      count: rows(links.filter(reads)),
      of: (r) => r.via === via || reads(r) || (r.kind === 'dispatches' && writers.has(r.to)),
    };
  });
  return [
    { title: 'Actions', items: row.owned.filter((o) => o.kind === 'action').map((o) => item(o, 'action')) },
    { title: 'Fields', items: fields },
    { title: 'Computed', items: [...selectors.values()].map((o) => item(o, 'computed')) },
  ];
}

/** Whether a relation reads the field `via` of `row`: itself, or through its getter. */
function readOf(row: PictureNode, via: string): (r: Relation) => boolean {
  const getter = row.owned.find((o) => o.kind === 'selector' && row.title + '.' + o.title === via)?.id;
  return (r) => (r.kind === 'reads' && r.via === via) || (getter !== undefined && r.to === getter);
}

function used(row: PictureNode): Section[] {
  const dispatches = new Map<string, Item>();
  const reads = new Map<string, Item>();
  for (const r of linksAt.get(row.id) ?? []) {
    const node = nodes.get(r.to);
    if (r.from !== row.id || !node) continue;
    const slice = nodes.get(rowIdOf(r.to))!.title;
    const item = (title: string, icon: Item['icon'], id: string): Item => ({
      id, title, icon, note: slice, node, count: 0, of: (x) => x.from === row.id && x.to === r.to && (id === r.to || x.via === r.via),
    });
    if (r.kind === 'dispatches') dispatches.set(r.to, item(node.title, 'action', r.to));
    else if (r.kind === 'uses') reads.set(r.to, item(node.title, 'computed', r.to));
    else if (r.kind === 'reads' && r.via.includes('.')) {
      reads.set(r.via, item(r.via.slice(r.via.indexOf('.') + 1), 'field', 'field:' + r.via));
    }
  }
  return [
    { title: 'Dispatches', items: [...dispatches.values()] },
    { title: 'Reads', items: [...reads.values()] },
  ];
}

/** The rows `item` relates the middle row to. */
const reached = (row: PictureNode, item: Item): Set<string> =>
  new Set(
    (linksAt.get(row.id) ?? [])
      .filter(item.of)
      .flatMap((r) => [rowIdOf(r.from), rowIdOf(r.to)])
      .filter((id) => id !== row.id),
  );

/** The id an owned action or selector has on its slice's card: a field's getter is the field. */
function cardIdOf(id: string): string {
  const n = nodes.get(id);
  const row = nodes.get(rowIdOf(id));
  return n?.kind === 'selector' && row?.fields?.includes(n.title) ? itemFor(row.title + '.' + n.title) : id;
}

/** A piece of a sentence: words, or a name that leads somewhere. */
type Part = string | { text: string; to?: Place };

/** The thing `id` as a name to click: where it leads is its row, with it chosen. */
function nameOf(id: string): Part {
  const n = nodes.get(id);
  if (!n) return { text: id.slice(id.indexOf(':') + 1) };
  const row = rowIdOf(id);
  return { text: n.title, to: row === id ? { row } : { row, item: cardIdOf(id) } };
}

/** `slice.field` as a name to click, without its slice when that is `home`. */
function fieldName(via: string, home: string): Part {
  const dot = via.indexOf('.');
  const slice = dot < 0 ? via : via.slice(0, dot);
  const row = 'substate:' + slice;
  const text = dot >= 0 && slice === home ? via.slice(dot + 1) : via;
  if (!nodes.has(row)) return { text };
  return { text, to: dot < 0 ? { row } : { row, item: itemFor(via) } };
}

/** The id a field's item has on its slice's card. */
const itemFor = (via: string): string => 'field:' + via;

/** `verb a, b and 4 more` — nothing at all when there is nothing to name. */
function said(verb: string, names: Part[], most = 5): Part[] {
  const byText = new Map(names.map((n) => [typeof n === 'string' ? n : n.text, n]));
  const list = [...byText.values()];
  if (!list.length) return [];
  const shown = list.length > most + 1 ? list.slice(0, most) : list;
  const out: Part[] = [verb + ' '];
  shown.forEach((n, i) => {
    if (i) out.push(i === list.length - 1 ? ' and ' : ', ');
    out.push(n);
  });
  if (shown.length < list.length) out.push(` and ${list.length - shown.length} more`);
  return out;
}

/** Two clauses as one, the second about what the first named. */
const both = (first: Part[], second: Part[]): Part[] => (first.length && second.length ? [...first, ', ', ...second] : first);

/** `clauses`, those that say something, as one sentence. */
function sentence(subject: Part, clauses: Part[][]): Part[] {
  const full = clauses.filter((c) => c.length);
  if (!full.length) return [subject];
  return [subject, ': ', ...full.flatMap((c, i) => (i ? ['; ', ...c] : c))];
}

/** An action or a field in words: what sets it off, what it does, who reads it. */
function aboutItem(item: Item): Part[] {
  const id = item.node.id;
  const row = nodes.get(rowIdOf(id))!;
  const links = linksAt.get(row.id) ?? [];
  const home = row.title;
  const subject = { text: item.title };
  if (item.icon === 'action') {
    const mine = links.filter((r) => r.from === id);
    const wrote = [...new Set(mine.filter((r) => r.kind === 'writes').map((r) => r.via))];
    const readers = wrote.flatMap((via) => links.filter(readOf(row, via)));
    return sentence(subject, [
      said('dispatched by', links.filter((r) => r.kind === 'dispatches' && r.to === id).map((r) => withVia(r))),
      // The slice's own getters reading it say nothing the card does not show.
      both(
        said('writes', mine.filter((r) => r.kind === 'writes').map((r) => fieldName(r.via || rowName(r.to), home))),
        said(wrote.length === 1 ? 'which is read by' : 'which are read by',
          readers.filter((r) => rowIdOf(r.from) !== row.id).map((r) => nameOf(r.from))),
      ),
      said('reads', mine.flatMap((r) =>
        r.kind === 'uses' ? [nameOf(r.to)] : r.kind === 'reads' ? [fieldName(r.via || rowName(r.to), home)] : [])),
      said('dispatches', mine.filter((r) => r.kind === 'dispatches').map((r) => nameOf(r.to))),
      said('waited for by', links.filter((r) => r.kind === 'waitsFor' && r.to === id).map((r) => nameOf(r.from))),
    ]);
  }
  const about = links.filter(item.of);
  const via = item.icon === 'field' ? home + '.' + item.title : null;
  const own = nodes.get(cardOwner(row, item));
  return sentence(subject, [
    said('written by', about.filter((r) => r.kind === 'writes' || r.kind === 'restores').map((r) => nameOf(r.from))),
    said('waits for', about.filter((r) => r.kind === 'waitsFor').map((r) => nameOf(r.to))),
    said('is made of', via ? [] : links.filter((r) => r.kind === 'reads' && r.from === id).map((r) => fieldName(r.via, home))),
    // Its own getter reading it is the same thing said twice.
    said('read by', about.filter((r) => EFFECT[r.kind] === 'reads' && r.from !== own?.id && r.from !== id).map((r) => nameOf(r.from))),
  ]);
}

/** The getter that hands a field over, or the item itself. */
const cardOwner = (row: PictureNode, item: Item): string =>
  row.owned.find((o) => o.kind === 'selector' && o.title === item.title)?.id ?? item.node.id;

const rowName = (id: string): string => nodes.get(rowIdOf(id))?.title ?? '';

/** The one that dispatches, with the callback it does it from. */
function withVia(r: Relation): Part {
  const from = nameOf(r.from);
  return typeof from === 'string' || !r.via ? from : { ...from, text: `${from.text} (${r.via})` };
}

const VERB: Record<EdgeKind, string> = {
  dispatches: 'dispatches',
  writes: 'writes',
  restores: 'restores',
  uses: 'reads',
  reads: 'reads',
  navigates: 'leads to',
  builds: 'builds',
  waitsFor: 'waits for',
};

/** What a relation is to, by name: the field when it names one, else the thing. */
const objectOf = (r: Relation, home: string): Part =>
  (r.kind === 'writes' || r.kind === 'reads') && r.via ? fieldName(r.via, home) : nameOf(r.to);

/** The relations between two rows in words, one clause for each thing that acts. */
function aboutPair(middle: PictureNode, near: Neighbour): Part[] {
  const actors = Map.groupBy(near.links, (r) => r.from);
  const out: Part[] = [];
  for (const [from, links] of actors) {
    if (out.length) out.push('; ');
    out.push(nameOf(from), ' ');
    const byVerb = Map.groupBy(links, (r) => VERB[r.kind] ?? r.kind);
    [...byVerb].forEach(([verb, rs], i) => {
      if (i) out.push(', ');
      out.push(...said(verb, rs.map((r) => objectOf(r, middle.kind === 'substate' ? middle.title : near.row.title))));
    });
    const vias = [...new Set(links.filter((r) => r.kind === 'dispatches' || r.kind === 'navigates').map((r) => r.via))]
      .filter(Boolean);
    if (vias.length && vias.length < 4) out.push(` (${vias.join(', ')})`);
  }
  return out;
}

/** A row in words: who is on either side of it. */
function aboutRow(row: PictureNode): Part[] {
  const { left, right } = around(row.id);
  const verb = (g: Group) => g.title[0].toLowerCase() + g.title.slice(1);
  return sentence(
    { text: row.title },
    [...left, ...right].map((g) => said(verb(g), g.rows.map((n) => nameOf(n.row.id)), 4)),
  );
}
