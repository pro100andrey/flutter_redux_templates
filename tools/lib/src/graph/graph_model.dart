/// The whole app as one graph: substates, actions, pages, selectors and
/// services, plus the relations between them.
///
/// Everything here is read parse-only, like the rest of frx. The point of this
/// model over the per-page `PageFlow` and the app-wide `RouteMap` is not new
/// data — it is *joined* data with the seams named: a consumer gets one object
/// instead of six, and the places frx could not follow arrive as [Unresolved]
/// entries rather than as edges that silently do not exist.
library;

import 'focus.dart';
import 'orphans.dart';

export 'focus.dart';

/// What an artifact is. The node id is `<kind>:<name>`, and for artifacts that
/// belong to a substate the name is qualified with it — `SetEmailAction` alone
/// is not an identifier, this repo has three of them.
enum NodeKind {
  substate,
  action,
  page,
  selector,
  service,
  persistor,

  /// Reads state but is neither a screen nor a service — a `StoreConnector` no
  /// route registers, like the one `MaterialApp.builder` wraps everything in.
  /// Here for the same reason [service] is: walking the router finds only what
  /// a route reaches, so a consumer outside it reads as nobody, and every
  /// selector it alone uses reads as dead.
  consumer,

  /// One field of a substate — `session.token`.
  ///
  /// **Never among [AppGraph.nodes].** A field is a place on a substate, and
  /// the graph draws it as the `via` of the edges into the substate rather
  /// than as a node of its own: a fifty-field slice would be fifty nodes, and
  /// every consumer of the graph would have to fold them back. The kind
  /// exists so the orphan list can name one — [AppGraph.orphans] — with
  /// the same record every other orphan has.
  field,
}

/// Node ids — `<kind>:<name>` — spelled in one place, so no reader builds one
/// by hand and none has to read a kind back out of one.
abstract final class NodeId {
  const NodeId._();

  static String substate(String field) => _of(NodeKind.substate, field);
  static String page(String page) => _of(NodeKind.page, page);

  /// An action's id. A modelled action's name is qualified with its
  /// substate — `ActionIndex` builds those — and a placeholder for one frx
  /// could not pin to a file is the bare class.
  static String action(String className) => _of(NodeKind.action, className);

  /// What the action id [id] carries past its [substate] — `SetEmailAction`,
  /// or `InstallSkillsAction._AgentWorking` for a private class qualified by
  /// its file — or null when [id] is not an action under [substate].
  static String? actionWithin(String id, String substate) {
    final prefix = action('$substate.');
    return id.startsWith(prefix) ? id.substring(prefix.length) : null;
  }

  static String selector(String type, String getter) =>
      _of(NodeKind.selector, '$type.$getter');
  static String service(String name) => _of(NodeKind.service, name);
  static String persistor(String className) =>
      _of(NodeKind.persistor, className);
  static String consumer(String name) => _of(NodeKind.consumer, name);
  static String field(String substate, String field) =>
      _of(NodeKind.field, '$substate.$field');

  static String _of(NodeKind kind, String name) => '${kind.name}:$name';
}

/// One artifact in the graph.
class GraphNode {
  const GraphNode({
    required this.id,
    required this.kind,
    required this.name,
    this.substate,
    this.file,
    this.line,
    this.column,
    this.resolved = true,
    this.fields = const {},
    this.stateFields,
  });

  /// `action:logIn.SetEmailAction`, `page:logIn`, `substate:session`.
  final String id;

  final NodeKind kind;

  /// The bare name — `SetEmailAction`, `logIn`, `ConnectivityDispatcher`.
  final String name;

  /// The substate this belongs to, for actions and selectors.
  final String? substate;

  /// Absolute path, when the artifact has a file of its own.
  final String? file;

  /// Where in [file] the artifact is declared, 1-based, when the file holds
  /// more than the one artifact. A selectors facade holds every selector in the
  /// app, so opening it at the top answers "which file" and not "which one".
  final int? line;
  final int? column;

  /// False when frx saw the artifact referenced but could not find its source —
  /// a dispatch of something that is not a `*Action` class, say. The node is
  /// still emitted so the edge pointing at it is not silently dropped; the
  /// matching [Unresolved] entry says why.
  final bool resolved;

  /// Kind-specific detail: `mixins`/`isAsync` for actions, `route`/`path` for
  /// pages, `type` for substates.
  final Map<String, Object?> fields;

  /// For a substate with a state class of ours, the fields that class
  /// declares — what a focus on `session.token` is checked against, and what
  /// the dead-field verdict walks. Null for a framework slice, which has
  /// nothing to list. `fields` in the JSON.
  final List<String>? stateFields;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind.name,
    'name': name,
    if (substate != null) 'substate': substate,
    if (file != null) 'file': file,
    if (line != null) 'line': line,
    if (column != null) 'column': column,
    if (!resolved) 'resolved': false,
    ...fields,
    if (stateFields != null) 'fields': stateFields,
  };
}

/// How two artifacts relate.
enum EdgeKind {
  /// An action writes a substate (`state.copyWith…`).
  writes,

  /// A page, action or service dispatches an action.
  dispatches,

  /// A page reaches another page (`GoAction.push`/`pop`).
  navigates,

  /// A selector, an action, a connector or the persistor reads a substate.
  /// `via` is the place read — `session.token`, or `session` for the whole
  /// slice — which is what a focus on one field keeps or drops the edge by.
  reads,

  /// The persistor puts a substate back on boot, building it from storage
  /// rather than dispatching. It changes state without an action, so a graph
  /// that only follows dispatches answers "who can change this" wrongly.
  restores,

  /// A page or connector constructs another connector — how a screen is
  /// composed out of regions — or a file constructs a service dispatcher.
  ///
  /// The one edge that is about *existence* rather than behaviour, and the
  /// reason it is here: a connector nothing builds cannot dispatch anything, so
  /// without it the actions it alone dispatches read as reached and the
  /// connector itself reads as nothing at all.
  builds,

  /// A selector reports an action's wait status (`isWaitingForType<X>`) — the
  /// reference that makes deleting the action break the selector.
  waitsFor,

  /// A connector, action, service or another selector calls a selector. The
  /// only edge that points *into* a selector, and so the only way to ask which
  /// ones nothing reads.
  uses,
}

/// One relation between two nodes.
class GraphEdge {
  const GraphEdge({
    required this.from,
    required this.to,
    required this.kind,
    this.via,
    this.condition,
    this.inferred = false,
  });

  final String from;
  final String to;
  final EdgeKind kind;

  /// What triggers it — a view-model callback, a `copyWith` field list, the
  /// getter name on a selector.
  final String? via;

  /// The `if` guarding it, when there is one.
  final String? condition;

  /// True when the target was deduced rather than read: a dispatch matched
  /// to an action by class name alone, a hop such an action makes, or a `pop`
  /// resolved to the only page that pushes it (see `NavEdge.inferred`).
  final bool inferred;

  /// Identity for de-duplication: two callbacks dispatching the same action
  /// contribute the same relation twice.
  String get key => '$from|$to|${kind.name}|$via|$condition';

  Map<String, Object?> toJson() => {
    'from': from,
    'to': to,
    'kind': kind.name,
    if (via != null) 'via': via,
    if (condition != null) 'condition': condition,
    if (inferred) 'inferred': true,
  };
}

/// What kind of gap an [Unresolved] entry is, by the name the JSON gives it.
enum UnresolvedKind {
  /// A dispatch frx could not pin to an action class in a file.
  dispatchTarget('dispatch-target'),

  /// A navigation whose destination the source does not state.
  popDestination('pop-destination'),

  /// A registered route with no connector file to read.
  routeConnector('route-connector'),

  /// An action under a folder `AppState` does not compose.
  orphanSubstate('orphan-substate'),

  /// An `isWaitingForType<T>` naming no single action.
  selectorAction('selector-action'),

  /// A selector whose body frx could follow in no way at all.
  selectorBody('selector-body'),

  /// A selector declared outside the facade.
  misplacedSelector('misplaced-selector'),

  /// A file read off the tree the analyzer recovered from broken source.
  unparsedFile('unparsed-file');

  const UnresolvedKind(this.wireName);

  /// The name in the JSON — what the editor and scripts match on.
  final String wireName;
}

/// Something frx saw but could not resolve.
///
/// This is the part a consumer cannot reconstruct: without it, a connection frx
/// failed to follow is indistinguishable from a connection that is not there,
/// and an agent reading the graph would conclude the latter.
class Unresolved {
  const Unresolved({
    required this.kind,
    required this.why,
    required this.owner,
    this.at,
    this.expr,
  });

  final UnresolvedKind kind;

  /// Why frx stopped, in a sentence a human or an agent can act on.
  final String why;

  /// The node whose reading hit the gap — `page:logIn`, `selector:logIn.email`.
  ///
  /// What makes a gap attributable, and therefore what lets
  /// [AppGraphFocus.focusOn] keep only the ones belonging to the subgraph it
  /// returns. [at] cannot do it: it is a display string.
  final String owner;

  /// The file to go read. No line number: the parse-only readers do not carry
  /// offsets, and inventing one would be worse than omitting it.
  final String? at;

  /// The source expression, when there is one to quote.
  final String? expr;

  Map<String, Object?> toJson() => {
    'kind': kind.wireName,
    'why': why,
    'owner': owner,
    if (at != null) 'at': at,
    if (expr != null) 'expr': expr,
  };
}

/// Which way an edge is followed out of the focus.
///
/// The distinction is load-bearing rather than cosmetic. The persistor and the
/// top-level connector are **hub** nodes: an undirected walk through one joins
/// substates that have nothing to do with each other, because the persistor
/// touches all of them. Direction is what excludes them.
enum GraphDirection {
  /// Edges pointing *at* the focus, followed backwards — "what breaks if I
  /// touch this". Text search finds occurrences and cannot say that changing a
  /// session token reaches a selector, then a composite selector, then the auth
  /// guard; the type analyzer knows types, not Redux semantics.
  inbound,

  /// Edges leading *out of* the focus — what it reaches.
  outbound,

  /// Both, which is what a focused read has always done.
  both;

  static GraphDirection parse(String value) =>
      GraphDirection.values.byName(value);
}

/// How a graph was narrowed, when it was.
///
/// Emitted with the graph because an impact answer is read as exhaustive, so a
/// silently truncated dependency list looks exactly like a short one. [depth]
/// null means the walk ran until it closed.
class GraphFocus {
  const GraphFocus({
    required this.node,
    required this.direction,
    required this.depth,
    required this.truncated,
    this.field,
  });

  final String node;
  final GraphDirection direction;

  /// The one field of a substate [node] the walk was narrowed to, when it was
  /// — see [AppGraphFocus.focusOn].
  final String? field;

  /// Hops followed, or null when unbounded.
  final int? depth;

  /// Whether the bound stopped the walk while there was still more to reach —
  /// the one fact that turns a short answer into an honest one.
  final bool truncated;

  Map<String, Object?> toJson() => {
    'node': node,
    if (field != null) 'field': field,
    'direction': direction.name,
    'depth': depth,
    'truncated': truncated,
  };
}

/// One entry of [AppGraph.orphans]: the artifact, and which use of it was
/// looked for and not found.
typedef Orphan = ({GraphNode node, String why});

/// The joined graph.
class AppGraph {
  /// The whole app, with its [orphans] computed here and nowhere else: each
  /// verdict is a sweep over every edge, and the JSON, the report and the
  /// `--fail-on-orphans` gate all read them.
  AppGraph({
    required this.nodes,
    required this.edges,
    this.unresolved = const [],
  }) : focus = null,
       orphans = orphansOf(nodes, edges);

  /// A subgraph carrying the whole graph's verdicts — see [orphans] — and
  /// built by [AppGraphFocus.focusOn].
  const AppGraph.focused({
    required this.nodes,
    required this.edges,
    required this.unresolved,
    required this.focus,
    required this.orphans,
  });

  final List<GraphNode> nodes;
  final List<GraphEdge> edges;
  final List<Unresolved> unresolved;

  /// How this graph was narrowed, or null when it is the whole app.
  final GraphFocus? focus;

  GraphNode? node(String id) {
    for (final n in nodes) {
      if (n.id == id) {
        return n;
      }
    }
    return null;
  }

  /// Artifacts nothing reaches, each with the reason — actions nothing
  /// dispatches, connectors and dispatchers nothing constructs, selectors and
  /// fields nothing reads.
  ///
  /// Not an error by itself: any of them can be reached from somewhere frx
  /// does not read, and in a template a selector can be API offered to whoever
  /// builds on it. But in a repo where frx wrote the callers, it usually means
  /// dead code.
  ///
  /// **Always the whole app's verdict, focused or not.** Whether anything
  /// dispatches an action is a question about every edge into it, and a
  /// focused subgraph holds only the ones inside its bound: judged there, an
  /// action a screen dispatches on every keystroke reads "no dispatcher found"
  /// the moment the screen sits one hop outside the focus — on the one list
  /// whose advice is to delete what it names. The same holds for a selector
  /// whose reader sits outside the bound, and for the fields behind it. So a
  /// focus keeps the entries of the graph it came from that are about what it
  /// shows.
  final List<Orphan> orphans;

  Map<String, Object?> toJson() => {
    'nodes': [for (final n in nodes) n.toJson()],
    'edges': [for (final e in edges) e.toJson()],
    'unresolved': [for (final u in unresolved) u.toJson()],
    'orphans': [
      for (final o in orphans) {'node': o.node.id, 'why': o.why},
    ],
    if (focus != null) 'focus': focus!.toJson(),
  };
}
