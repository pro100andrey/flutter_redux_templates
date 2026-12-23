/// Narrowing a graph to what surrounds one of its nodes.
library;

import 'graph_model.dart';

/// The focused read of an [AppGraph].
extension AppGraphFocus on AppGraph {
  /// The subgraph within [depth] hops of [id] — "show me everything around the
  /// login screen", or, with [GraphDirection.inbound], "what breaks if I touch
  /// this".
  ///
  /// [depth] null follows the edges until the set closes. Unbounded is the
  /// sensible default for an impact question and terminates for the same reason
  /// a bounded one does: the node set is finite and each pass either grows it
  /// or stops.
  ///
  /// [field] narrows a substate focus to one field of it — "who touches
  /// `console.seq`", not "who touches `console`". A slice with fifty fields is
  /// a hub: every selector on it reads it, every setter writes it, and an
  /// inbound walk from the slice is the whole app. The edges at the focus are
  /// kept when their `via` names the field, or names the whole slice — a flat
  /// `copyWith(console: …)` and the persistor's restore change every field —
  /// and the walk goes on from what is left. Edges elsewhere are untouched.
  AppGraph focusOn(
    String id, {
    int? depth = 1,
    GraphDirection direction = GraphDirection.both,
    String? field,
  }) {
    final substate = node(id)?.name;
    final edges = field == null
        ? this.edges
        : [
            for (final e in this.edges)
              if ((e.from != id && e.to != id) ||
                  _touchesField(e, substate, field))
                e,
          ];

    Set<String> expand(Set<String> from) {
      final next = {...from};
      for (final e in edges) {
        if (direction != GraphDirection.inbound && from.contains(e.from)) {
          next.add(e.to);
        }
        if (direction != GraphDirection.outbound && from.contains(e.to)) {
          next.add(e.from);
        }
      }
      return next;
    }

    var reached = {id};
    var closed = false;
    for (var i = 0; depth == null || i < depth; i++) {
      final next = expand(reached);
      if (next.length == reached.length) {
        closed = true;
        break;
      }
      reached = next;
    }
    // One hop past the bound, to tell "there was nothing more" from "the bound
    // stopped me" — which is the difference between a short answer and a wrong
    // one.
    final truncated = !closed && expand(reached).length > reached.length;

    return AppGraph.focused(
      nodes: [
        for (final n in nodes)
          if (reached.contains(n.id)) n,
      ],
      edges: [
        for (final e in edges)
          if (reached.contains(e.from) && reached.contains(e.to)) e,
      ],
      // Scoped to the subgraph. Kept whole, a gap belonging to an unrelated
      // page was reported against whatever you focused, which misattributes it
      // — and the one thing this list exists to do is say where the answer is
      // incomplete.
      unresolved: [
        for (final u in unresolved)
          if (reached.contains(u.owner)) u,
      ],
      focus: GraphFocus(
        node: id,
        field: field,
        direction: direction,
        depth: depth,
        truncated: truncated,
      ),
      orphans: [
        for (final o in orphans)
          if (_showsOrphan(o.node, reached, id, field)) o,
      ],
    );
  }

  /// Whether a focus on [id], narrowed to [field] when it was, that [reached]
  /// what it did shows the orphan [node].
  ///
  /// A field is never among the nodes, so it is shown with its substate — and,
  /// with the focus narrowed to one field of that substate, only when it is
  /// that field: the slice's other fields were left out of the answer on
  /// purpose.
  static bool _showsOrphan(
    GraphNode node,
    Set<String> reached,
    String id,
    String? field,
  ) {
    if (node.kind != NodeKind.field) {
      return reached.contains(node.id);
    }
    final substate = NodeId.substate(node.substate!);
    return reached.contains(substate) &&
        (field == null ||
            substate != id ||
            node.name == '${node.substate}.$field');
  }

  /// Whether an edge at the node of [substate] concerns [field] of it.
  ///
  /// `via` on an edge into a substate is the place touched — `console.seq`,
  /// or `console` for the whole slice — and an edge with no `via` at all
  /// (the persistor's) touches the whole slice too.
  static bool _touchesField(GraphEdge e, String? substate, String field) {
    final via = e.via;
    return via == null ||
        via == substate ||
        via == '$substate.$field' ||
        via.startsWith('$substate.$field.');
  }
}
