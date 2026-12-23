// What the FRX Map draws — the contract between `src/map/`, which folds the
// wiring graph into it, and `src/page/`, the page scripts that draw it.
//
// A declaration file rather than a module with code, because it is read by two
// programs that emit to different places: the extension (CommonJS, into `out/`)
// and the page (a plain script, into `media/map/`). A `.d.ts` is included by
// both and emitted by neither, so the page's build cannot leave a stray
// `picture.js` beside the page. The graph's kinds come the same way, from the
// generated `graph.d.ts`: the page cannot import `contract.ts`, which has values.
import type { EdgeKind, NodeKind } from '../generated/graph';

/** One drawable node: what it says, and what opening it reveals. */
export interface PictureNode {
  id: string;
  /** The graph's kind — `page`, `consumer`, `service`, `persistor`, `substate`, `action`, `selector`. */
  kind: NodeKind;
  /** What it is called in the picture: an action and a selector by their short names. */
  title: string;
  /** The name the source declares, when [title] is not it. */
  name?: string;
  subtitle: string;
  file: string | null;
  line?: number;
  column?: number;
  /** What it owns, collapsed — shown as a count, expanded on demand. */
  owned: PictureNode[];
  /** A screen's route type, which is how a flow names where a hop lands. */
  route?: string;
  /** A slice's own fields, in the order its class declares them. */
  fields?: string[];
  /** What it builds — drawn nested under it, in place of a `builds` wire. */
  built: PictureNode[];
}

/** Which way an edge is routed. */
export type Side = 'across' | 'left' | 'right';

/** One relation, between the two things it is between: what kind, and what triggers it. */
export interface Relation {
  kind: EdgeKind;
  /** A view-model callback, a `slice.field`, a getter name — or ''. */
  via: string;
  /**
   * The ends as the graph has them, before the fold: an action or a selector,
   * where the line is drawn to its slice. The line does not need them; what is
   * said about it does: "changes logIn" is the shape, "dispatches logIn
   * (onSubmit)" is what a reader came to find out.
   */
  from: string;
  to: string;
}

/**
 * A line between two drawn nodes, carrying every relation between them.
 *
 * **One line per pair, not per relation.** A page that both dispatches into a
 * substate and reads it is two relations with the same two endpoints; drawn
 * separately they lie exactly on top of each other — indistinguishable anywhere,
 * and doubling every crossing they take part in. Direction is folded in too: the
 * picture draws no arrowheads, so two pages that navigate to each other are one
 * stroke, and saying it twice says nothing twice.
 */
export interface PictureEdge {
  from: string;
  to: string;
  relations: Relation[];
  /**
   * `across` the middle, or out into the margin on its own side.
   *
   * Decided in `map/picture.ts` rather than in the webview so it can be tested, and so
   * the drawing stays a drawing. An edge joining two nodes of one column has no
   * business crossing the middle: drawn straight it leaves a node's right edge
   * and enters a neighbour's left edge in the *same* column, looping across the
   * whole canvas and crossing everything in between.
   */
  side: Side;
}

/** Where the picture's own edges are incomplete. */
export interface PictureGap {
  /** The kind of gap and the expression that hit it. */
  what: string;
  /** The file, relative to the repo when the root is known — or ''. */
  at: string;
  why: string;
}

/** What the webview draws. */
export interface Picture {
  /**
   * Everything that acts on state: pages, services, the persistor, consumers.
   *
   * The roots only — a connector something here builds is under its builder's
   * `built`, however deep, and appears nowhere else.
   */
  actors: PictureNode[];
  /** The state itself: the substates. */
  state: PictureNode[];
  edges: PictureEdge[];
  /** What a row does to itself — an action writing its own slice. No line; words. */
  inside: Relation[];
  gaps: PictureGap[];
  /** How many pairs of edges cross the middle, after ordering. */
  crossings: number;
}

/**
 * A picture as the page is handed it: without [Picture.crossings], which is
 * what the ordering achieved — the tests assert it, the drawing has no use
 * for it.
 */
export type Drawable = Omit<Picture, 'crossings'>;

/** The page's three views of the same subject. */
export type Tab = 'state' | 'navigation' | 'flow';

/** Where the reader stands: a row, and one thing on its card when they chose one. */
export interface Place {
  row: string;
  item?: string;
}

/** What the page remembers across a reload, through the webview's state. */
export interface PageState {
  tab?: Tab;
  /** Whether *State* shows every row at once rather than one and its neighbours. */
  all?: boolean;
  /** The way here, oldest first; the last is where the reader stands. */
  trail?: Place[];
  /** The rows whose regions are folded. */
  folded?: string[];
  /** Which column the last draw placed — 0 actors, 1 state, -1 neither yet. */
  placed?: number;
}

/** One screen of `frx flow --routes --json`. */
export interface RoutePage {
  page: string;
  path?: string;
  initial?: boolean;
  public?: boolean;
}

/** One hop between screens; without `to`, back to wherever the reader came from. */
export interface RouteHop {
  from: string;
  to?: string;
  method: string;
  via?: string;
  condition?: string;
}

/** What *Navigation* draws: `frx flow --routes --json`, as far as the page reads it. */
export interface Routes {
  pages: RoutePage[];
  edges: RouteHop[];
}

/** One dispatch of a use case, or of an action. */
export interface FlowStep {
  kind: string;
  target: string;
  /** The entry of [Flow.actions] it is, when that is not [target]. */
  action?: string;
  route?: string;
  awaited?: boolean;
  condition?: string;
  opaque?: boolean;
}

/** What one action does. */
export interface FlowAction {
  class: string;
  mixins: string[];
  isAsync: boolean;
  writes?: string;
  dispatches: FlowStep[];
  throwsUserException: boolean;
  file?: string;
}

/** What *Flow* draws: `frx flow <page> --json`, as far as the page reads it. */
export interface Flow {
  page: string;
  useCases: { label: string; owner?: string; steps: FlowStep[] }[];
  actions: Record<string, FlowAction>;
  untraced?: { connectorClass: string; count: number }[];
}

/** What the page sends the editor. */
export type PageMessage =
  | { type: 'open'; file: string; line?: number; column?: number }
  | { type: 'refresh' }
  /** Read the hops between screens, or one screen's use cases. */
  | { type: 'routes' }
  | { type: 'flow'; page: string }
  /** The same as a mermaid diagram, in the editor's preview: a page's, or every screen's. */
  | { type: 'diagram'; page?: string };

/** What the editor sends the page. */
export type EditorMessage =
  /** A newer picture, to draw in place. */
  | { type: 'picture'; picture: Drawable }
  /** Stand on a row, when one is named, in the view that is. */
  | { type: 'show'; id?: string; tab?: Tab }
  /** What was asked for; null when frx could not read it. */
  | { type: 'routes'; routes: Routes | null }
  | { type: 'flow'; page: string; flow: Flow | null };
