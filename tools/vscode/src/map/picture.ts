// The FRX Map's picture: the wiring graph folded into what gets drawn — two
// columns, the lines between them and the gaps. Pure, so it is tested without a
// panel.
import type { NodeKind } from '../generated/contract';
import { OWNED_KINDS, actionLabel, ownedBySubstate } from '../graph_model';
import { nesting, orderColumns } from '../layout';
// The picture's types live in `page/picture.d.ts`, which the page script reads
// too: one contract, checked on both sides of the webview boundary.
import type { Picture, PictureEdge, PictureNode, Relation, Side } from '../page/picture';
import type { AppGraph, GraphNode } from '../queries';

export type { Picture, PictureNode } from '../page/picture';

/** Node kinds that act on state rather than being state. */
const ACTOR_KINDS: ReadonlySet<NodeKind> = new Set(['page', 'service', 'persistor', 'consumer']);

/**
 * Fold the graph into what gets drawn.
 *
 * Actions and selectors are **collapsed into their owning substate**, and every
 * edge that ends on one is rewritten to that substate. So a page that dispatches
 * `SetEmailAction` draws one line to `logIn`, and a page that dispatches four of
 * its actions still draws one — which is the difference between a shape and a
 * hairball.
 */
export function picture(graph: AppGraph, root = ''): Picture {
  const byId = new Map(graph.nodes.map((n) => [n.id, n]));
  /** The node an id is drawn as: itself, or the substate that owns it. */
  const drawnAs = (id: string): string | null => {
    const n = byId.get(id);
    if (!n) return null;
    if (OWNED_KINDS.has(n.kind)) return n.substate ? `substate:${n.substate}` : null;
    return id;
  };

  const owned = ownedBySubstate(graph);

  const state: PictureNode[] = [];
  const actors: PictureNode[] = [];
  for (const n of graph.nodes) {
    if (n.kind === 'substate') {
      state.push({
        ...leaf(n, n.type ?? ''),
        owned: (owned.get(n.name) ?? []).map((c) => leaf(c, c.kind)),
      });
    } else if (ACTOR_KINDS.has(n.kind)) {
      actors.push(leaf(n, n.kind === 'page' ? (n.path ?? 'page') : n.kind));
    }
  }
  // By name first, so what follows is a function of the graph rather than of the
  // order the reader happened to arrive in — and so the rows that end up with no
  // barycenter stay alphabetical among themselves.
  sortByTitle(state);
  sortByTitle(actors);

  // De-duplicated: several callbacks reaching the same substate are one relation.
  const inState = new Set(state.map((n) => n.id));
  const inActors = new Set(actors.map((n) => n.id));
  // What the nesting shows, decided once — the layout cuts a build cycle the
  // same way, so a relation the cut left out is still drawn as a line.
  const under = nesting(actors.map((n) => n.id), builders(graph.edges, actors));
  // One line per pair, carrying every relation between them.
  const edges = new Map<string, PictureEdge>();
  // Where a fold pointed at a row that is not drawn. An action's substate is
  // the folder it sits in, and the CLI does not check that `AppState` still
  // composes it — the doctor reports that as an orphan — so an edge into an
  // orphan folds to a substate no column has. Drawn, it was a line to nowhere
  // that threw on the page's first draw and took the hover, the refresh and
  // the gaps box with it. It is a gap, and goes where the gaps go.
  const dangling: Picture['gaps'] = [];
  for (const e of graph.edges) {
    const from = drawnAs(e.from);
    const to = drawnAs(e.to);
    if (!from || !to || from === to) continue;
    const missing = [from, to].find((id) => !inState.has(id) && !inActors.has(id));
    if (missing) {
      dangling.push({
        what: `${e.kind}  ${e.from} → ${e.to}`,
        at: '',
        why: `folds onto ${missing}, which the picture does not draw — a substate AppState no longer composes?`,
      });
      continue;
    }
    // The one relation the nesting says: a row sits under the row that builds
    // it, so the line would say it twice. A second builder keeps its line —
    // the row can only sit under one.
    if (e.kind === 'builds' && under.get(to) === from) continue;
    // Keyed by the *unordered* pair: one line joins two rows however many
    // relations run between them and whichever way round they run.
    const key = [from, to].sort().join('|');
    let line = edges.get(key);
    if (!line) {
      line = {
        from,
        to,
        relations: [],
        side: sideOf(from, to, inState, inActors),
      };
      edges.set(key, line);
    }
    // The end the fold moved, if either: an edge into an action or a selector
    // is drawn to the substate, and the pane says which one it was. The target
    // first, when both moved — an action that dispatches another substate's
    // action is a line between two substates, and what it names is the action
    // dispatched, not the one dispatching.
    const folded = e.to !== to ? e.to : e.from !== from ? e.from : undefined;
    const relation: Relation = {
      kind: e.kind,
      via: e.via ?? '',
      reversed: line.from !== from,
      ...(folded ? { through: folded } : {}),
    };
    // Two callbacks that dispatch the same action the same way, by the same
    // trigger, are one relation — but two different triggers are two, and so
    // are two different actions behind one trigger; the pane names each.
    const said = line.relations.some(
      (r) =>
        r.kind === relation.kind &&
        r.via === relation.via &&
        r.reversed === relation.reversed &&
        r.through === relation.through,
    );
    if (!said) line.relations.push(relation);
  }

  // Ordered to reduce crossings. At this size the number of crossings is decided
  // entirely by the order of the two columns, and alphabetical order has nothing
  // to do with the edges — on this repository it left 44 of them where two were
  // available. Same-column edges are left out of the count because they have
  // no span across the middle to cross anything with, not because of where they
  // are drawn.
  const drawn = [...edges.values()];
  const ordering = orderColumns(
    actors.map((n) => n.id),
    state.map((n) => n.id),
    drawn,
    under,
  );

  // Where along a row each line attaches is not decided here. It used to be —
  // a slot per edge end, by the row the far end lands on — but which lines
  // exist is now the drawing's business: a folded row takes over the lines of
  // everything under it, and the slots have to follow. See `slotsOf` in the page.

  return {
    actors: nested(inOrder(actors, ordering.actors), under),
    state: inOrder(state, ordering.state),
    edges: drawn,
    gaps: [
      ...graph.unresolved.map((u) => ({
        what: [u.kind, u.expr].filter(Boolean).join('  '),
        at: u.at ? relativeTo(root, u.at) : '',
        why: u.why,
      })),
      ...dangling,
    ],
    crossings: ordering.crossings,
  };
}

/**
 * `nodes`, arranged as `order` says.
 *
 * The ordering is a permutation of the ids it was given, so every lookup hits.
 * Asserted rather than defended with a filter: a filter would silently drop a
 * node from the picture, which is the one failure here nobody would notice.
 */
function inOrder(nodes: PictureNode[], order: string[]): PictureNode[] {
  const byId = new Map(nodes.map((n) => [n.id, n]));
  return order.map((id) => {
    const node = byId.get(id);
    if (!node) throw new Error(`the layout invented a node: ${id}`);
    return node;
  });
}

/**
 * `file` without the `root` prefix, when it has one.
 *
 * The CLI names files absolutely, and an absolute path in a 700px box breaks
 * mid-word at the width. The repo-relative form is what the rest of the editor
 * shows for the same file, and it is the part that says anything.
 */
function relativeTo(root: string, file: string): string {
  if (!root) return file;
  const prefix = root.endsWith('/') || root.endsWith('\\') ? root : root + '/';
  return file.startsWith(prefix) ? file.slice(prefix.length) : file;
}

/**
 * Each actor that something builds, mapped to the row it is drawn under.
 *
 * A row can sit under one builder. When several build it — a page constructs a
 * region, and so does a bar inside that page — it goes under the first by name,
 * which is the order `actors` arrives in, and the others keep their wire. First
 * by name rather than by some measure of which builder is "closer": there is no
 * such measure that does not depend on the answer, and the picture has to be a
 * function of the graph.
 */
function builders(
  edges: readonly { from: string; to: string; kind: string }[],
  actors: readonly PictureNode[],
): Map<string, string> {
  const rank = new Map(actors.map((n, i) => [n.id, i]));
  const builtBy = new Map<string, string>();
  for (const e of edges) {
    if (e.kind !== 'builds' || !rank.has(e.from) || !rank.has(e.to)) continue;
    const held = builtBy.get(e.to);
    if (held === undefined || rank.get(e.from)! < rank.get(held)!) builtBy.set(e.to, e.from);
  }
  return builtBy;
}

/**
 * `rows`, re-nested by `under`: the roots, each holding what it builds.
 *
 * The rows arrive flat from the ordering, builder before built — which is what
 * lets one pass do it: a row's builder is already placed when the row is met.
 * Asserted rather than tolerated: `under` is the nesting the ordering laid the
 * rows out by, so a builder that is not yet placed is the two disagreeing, and
 * a row silently promoted to a root is the failure nobody would notice.
 */
function nested(rows: readonly PictureNode[], under: ReadonlyMap<string, string>): PictureNode[] {
  const roots: PictureNode[] = [];
  const placed = new Map<string, PictureNode>();
  for (const row of rows) {
    const builder = under.get(row.id);
    if (builder === undefined) {
      roots.push(row);
    } else {
      const holder = placed.get(builder);
      if (!holder) throw new Error(`the layout put ${row.id} before ${builder}, which builds it`);
      holder.built.push(row);
    }
    placed.set(row.id, row);
  }
  return roots;
}

/**
 * Which way an edge runs: across the middle, or out into one column's margin.
 *
 * Both columns are tested rather than one — "not in state" is not the same claim
 * as "in actors", and reading it that way would quietly label an edge to a node
 * in neither column as belonging to the left margin. Nothing produces such an
 * edge today; a new node kind would.
 */
function sideOf(
  from: string,
  to: string,
  inState: ReadonlySet<string>,
  inActors: ReadonlySet<string>,
): Side {
  if (inState.has(from) && inState.has(to)) return 'right';
  if (inActors.has(from) && inActors.has(to)) return 'left';
  return 'across';
}

/**
 * A graph node as a drawable leaf. A selector sheds its `Select…` qualifier;
 * an action keeps whatever its id carries past the substate — a private step
 * is `InstallSkillsAction._AgentWorking`, because two files in one substate
 * can each declare an `_AgentWorking`, and two rows titled alike read as one
 * artifact drawn twice.
 */
function leaf(n: GraphNode, subtitle: string): PictureNode {
  const title =
    n.kind === 'selector'
      ? (n.name.split('.').pop() ?? n.name)
      : n.kind === 'action'
        ? actionLabel(n)
        : n.name;
  return {
    id: n.id,
    kind: n.kind,
    title,
    subtitle,
    file: n.file ?? null,
    line: n.line,
    column: n.column,
    owned: [],
    built: [],
  };
}

function sortByTitle(nodes: PictureNode[]): void {
  nodes.sort((a, b) => a.title.localeCompare(b.title));
}
