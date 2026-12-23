/// Which artifacts of a graph nothing was found to use: actions, connectors,
/// selectors and state fields.
library;

import 'graph_model.dart';

/// Every artifact of [nodes] no edge of [edges] shows a use of — see
/// [AppGraph.orphans].
List<Orphan> orphansOf(List<GraphNode> nodes, List<GraphEdge> edges) {
  final dispatched = {
    for (final e in edges)
      if (e.kind == EdgeKind.dispatches) e.to,
  };
  final deadSelectors = _deadSelectors(nodes, edges);
  return [
    for (final n in nodes)
      if (n.kind == NodeKind.action && n.resolved && !dispatched.contains(n.id))
        (node: n, why: 'no dispatcher found'),
    ..._unbuiltConnectors(nodes, edges),
    ...deadSelectors,
    ..._deadFields(nodes, edges, {for (final d in deadSelectors) d.node.id}),
  ];
}

/// Connectors and service dispatchers no file constructs.
///
/// In-degree on [EdgeKind.builds], not reachability, and the difference is
/// deliberate: "no file anywhere constructs this class" is a claim the source
/// settles, while "not reachable from the app's root widget" needs frx to
/// know which widget that is — and being wrong about *that* would report a
/// live screen as dead, which is the failure this whole list exists not to
/// have. A chain of two connectors that only build each other is therefore
/// not reported. That is the honest bound, and it errs the safe way.
///
/// A dispatcher by the same rule: it is constructed where the app wires its
/// services, and one nothing constructs is dead with every action only it
/// dispatches — which is better said once, of the dispatcher, than once per
/// action.
List<Orphan> _unbuiltConnectors(
  List<GraphNode> nodes,
  List<GraphEdge> edges,
) {
  final built = {
    for (final e in edges)
      if (e.kind == EdgeKind.builds) e.to,
  };
  return [
    for (final n in nodes)
      // Connectors and services only. A [NodeKind.consumer] is any file frx
      // read that turned out to dispatch, read a selector or compose a
      // screen, and "nothing constructs `RunEnv`" is not a claim about dead
      // code — it is a claim about a class that was never a widget.
      if ((n.kind == NodeKind.consumer && n.name.endsWith('Connector') ||
              n.kind == NodeKind.service) &&
          !built.contains(n.id))
        (node: n, why: 'no construction found'),
  ];
}

/// Selectors no live consumer reaches.
///
/// Reachability, not in-degree: a selector read only by another selector that
/// nothing reads is dead just the same, and counting callers would report the
/// chain as healthy. Live roots are the `uses` edges that come from something
/// other than a selector — a connector, an action, a service.
List<Orphan> _deadSelectors(
  List<GraphNode> nodes,
  List<GraphEdge> edges,
) {
  final selectors = {
    for (final n in nodes)
      if (n.kind == NodeKind.selector) n.id,
  };
  final usedBy = <String, Set<String>>{};
  for (final e in edges) {
    if (e.kind == .uses) {
      usedBy.putIfAbsent(e.to, () => {}).add(e.from);
    }
  }

  // Seed with the selectors a non-selector reads, then follow `uses` inward
  // until nothing new goes live. Bounded by the selector count: each pass
  // adds at least one, or stops.
  final live = <String>{
    for (final entry in usedBy.entries)
      if (entry.value.any((from) => !selectors.contains(from))) entry.key,
  };

  for (var pass = 0; pass < selectors.length; pass++) {
    final before = live.length;
    for (final entry in usedBy.entries) {
      if (entry.value.any(live.contains)) {
        live.add(entry.key);
      }
    }

    if (live.length == before) {
      break;
    }
  }

  return [
    for (final n in nodes)
      if (n.kind == .selector && !live.contains(n.id))
        (
          node: n,
          why: usedBy.containsKey(n.id)
              ? 'read only by selectors with no reader found'
              : 'no reader found',
        ),
  ];
}

/// Fields of a substate nothing reads — written, often, and never looked
/// at.
///
/// The question a dead selector could not settle. `SelectSetup.agentErrorOn`
/// on the dead list says the *getter* is unused; whether the field behind
/// it is, depends on every reducer and connector that might read the state
/// directly — which the `reads` edges now record, by field. So: a field is
/// live when something reads it that is not itself a dead selector, or
/// when anything live reads the whole slice — `state.session` handed on,
/// or a getter returning it, or a getter *on* it (`session.hasToken`) — since
/// that is a read of every field, and
/// guessing otherwise would report a live field as dead. The persistor's
/// reads do not count: it saves the slice, it does not use it.
///
/// Only for a substate whose node lists its `fields`, which is one with a
/// state class of ours; a framework slice has nothing to list.
List<Orphan> _deadFields(
  List<GraphNode> nodes,
  List<GraphEdge> edges,
  Set<String> deadSelectorIds,
) {
  final kindOf = {for (final n in nodes) n.id: n.kind};
  bool live(String reader) => !deadSelectorIds.contains(reader);

  final out = <Orphan>[];
  for (final n in nodes) {
    if (n.kind != NodeKind.substate) {
      continue;
    }
    final fields = n.stateFields;
    if (fields == null || fields.isEmpty) {
      continue;
    }

    final substate = n.name;
    final readersOf = <String, Set<String>>{};
    final wholeReaders = <String>{};
    final written = <String>{};
    var wholeWritten = false;
    for (final e in edges) {
      if (e.to != n.id) {
        continue;
      }
      final via = e.via;
      final whole = via == null || via == substate;
      final field = whole ? null : _fieldOf(via, substate);
      if (e.kind == .reads && kindOf[e.from] != NodeKind.persistor) {
        // A name that is not a field is a getter or an extension on the
        // slice — `session.hasToken` — and which fields its body reads is
        // not followed, so it reads the whole slice.
        if (whole || (field != null && !fields.contains(field))) {
          wholeReaders.add(e.from);
        } else if (field != null) {
          readersOf.putIfAbsent(field, () => {}).add(e.from);
        }
      } else if (e.kind == .writes) {
        if (whole) {
          wholeWritten = true;
        } else if (field != null) {
          written.add(field);
        }
      }
    }

    if (wholeReaders.any(live)) {
      continue;
    }
    for (final field in fields) {
      if ((readersOf[field] ?? const {}).any(live)) {
        continue;
      }
      out.add((
        node: GraphNode(
          id: NodeId.field(substate, field),
          kind: NodeKind.field,
          name: '$substate.$field',
          substate: substate,
          file: n.file,
        ),
        why: wholeWritten || written.contains(field)
            ? 'written, no reader found'
            : 'no reader found',
      ));
    }
  }
  return out;
}

/// `session.token` → `token`; `session.user.name` → `user`; anything not
/// under [substate] → null.
String? _fieldOf(String via, String substate) {
  final prefix = '$substate.';
  if (!via.startsWith(prefix)) {
    return null;
  }
  final rest = via.substring(prefix.length);
  final dot = rest.indexOf('.');
  return dot < 0 ? rest : rest.substring(0, dot);
}
