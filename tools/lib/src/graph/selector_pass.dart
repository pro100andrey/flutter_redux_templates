/// The selector pass: a node for each selector the facade declares, what it
/// reads and waits for, and who reads it.
library;

import '../ast/source_index.dart';
import '../flow/flow_model.dart';
import 'graph_model.dart';
import 'graph_read.dart';
import 'selector_reader.dart';
import 'selector_uses.dart';

/// The `Select<Pascal>` extension types in `selectors.dart`.
///
/// Selectors are what makes deleting an action break something far away:
/// `isWaitingForType<ForgotPasswordAction>()` names the class with no import
/// of its own to follow, so nothing else in the graph records the reference.
void addSelectors(GraphRead shared) {
  final GraphRead(:workspace, :graph, :substates, :actions) = shared;
  final file = workspace.selectorsFile;
  if (!sourceIndex.exists(file.path)) {
    return;
  }

  final parsed = sourceIndex.unitFor(file);
  final catalog = SelectorCatalog.of(
    parsed,
    substates: [for (final s in substates) s.field],
  );

  for (final s in catalog.selectors) {
    final id = s.id;
    // Every selector in the app shares this one file, so the offset is what
    // makes the node point at the getter rather than at the facade.
    final at = parsed.lineInfo.getLocation(s.offset);
    graph.addNode(
      GraphNode(
        id: id,
        kind: NodeKind.selector,
        name: '${s.type}.${s.getter}',
        substate: catalog.substateOf(s),
        file: file.path,
        line: at.lineNumber,
        column: at.columnNumber,
      ),
    );

    // One edge per field read, labelled with it — `session.token` — so a
    // focus on the field keeps this edge and drops the slice's other
    // forty-nine. The getter is the `from` node; it need not be said twice.
    for (final r in s.reads) {
      if (!graph.hasSubstate(r.substate)) {
        continue;
      }
      graph.addEdge(
        GraphEdge(
          from: id,
          to: NodeId.substate(r.substate),
          kind: EdgeKind.reads,
          via: r.label,
        ),
      );
    }

    // A composite reads other selectors; those are `uses` edges like any
    // consumer's, so a chain read only by a dead composite reads as dead too.
    final body = s.body;
    final uses = body == null
        ? <String>{}
        : (selectorUsesIn(
            body,
            catalog.callSitesWithin(s.ownerType),
            hops: catalog.hops,
          )..remove(id));
    for (final target in uses) {
      graph.addEdge(
        GraphEdge(from: id, to: target, kind: EdgeKind.uses, via: s.getter),
      );
    }

    for (final className in s.waitsForActions) {
      final candidates = actions.named(className);
      if (candidates.length == 1) {
        graph.addEdge(
          GraphEdge(
            from: id,
            to: candidates.single.id,
            kind: EdgeKind.waitsFor,
            via: s.getter,
          ),
        );
        continue;
      }

      // The type argument may name a *mixin* rather than a class, and then it
      // means every action carrying it. `WaitAction.add(this)` files the
      // action itself as the flag and `isWaitingForType<T>` tests
      // `flag is T`, so `isWaitingForType<WaitingAction>()` — the modal
      // barrier's whole question — waits for all of them at once.
      final byMixin = actions.withMixin(className);
      if (candidates.isEmpty && byMixin.isNotEmpty) {
        for (final a in byMixin) {
          graph.addEdge(
            GraphEdge(
              from: id,
              to: a.id,
              kind: EdgeKind.waitsFor,
              via: s.getter,
            ),
          );
        }
        continue;
      }

      graph.unresolved.add(
        Unresolved(
          kind: .selectorAction,
          owner: id,
          at: file.path,
          expr: 'isWaitingForType<$className>',
          why: candidates.isEmpty
              ? 'no action class by that name under business/lib/redux'
              : '${candidates.length} substates declare a $className — the '
                    'type argument alone does not say which',
        ),
      );
    }

    // A composite whose selectors *were* resolved is no longer a blind spot:
    // its dependencies are the `uses` edges above. Only a body frx could
    // follow in no way at all belongs here — a list that cries wolf gets
    // ignored, and the real gaps go with it.
    if (s.reads.isEmpty && s.waitsForActions.isEmpty && uses.isEmpty) {
      graph.unresolved.add(
        Unresolved(
          kind: .selectorBody,
          owner: id,
          at: file.path,
          expr: '${s.type}.${s.getter}',
          why:
              'reads neither `_state.<substate>` nor an action type — a '
              'composite built from other selectors, whose dependencies are '
              'not recorded',
        ),
      );
    }
  }

  // ---- who reads them --------------------------------------------------
  // The only edges that point *into* a selector, and so the only way to ask
  // which ones nothing reads. Scanned from source rather than resolved: a
  // selector call is a plain getter, with no dispatch or annotation to key
  // on.
  //
  // Every Dart file of the app's own packages, not just the ones that already
  // have a node. A read is a read whether or not frx models the reader, and
  // scanning only modelled files would report the selectors that only an
  // unrouted connector uses as dead — the one mistake here that costs
  // working code.
  final facade = sourceIndex.keyOf(file.path);
  for (final consumer in shared.consumers.values) {
    if (consumer.path == facade) {
      continue; // the facade itself
    }
    final facades = facadesIn(consumer.unit);
    shared.attribute(
      consumer,
      (node) => selectorUsesIn(
        node,
        catalog.callSites,
        facades: facades,
        hops: catalog.hops,
      ),
      (from, target) =>
          graph.addEdge(GraphEdge(from: from, to: target, kind: .uses)),
    );
  }
}
