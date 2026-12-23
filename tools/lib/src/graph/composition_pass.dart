/// The composition pass: which file builds which connector and dispatcher.
library;

import 'dart:io';

import '../ast/declarations.dart';
import 'graph_model.dart';
import 'graph_read.dart';

/// Which connector builds which, so "nothing builds this one" is sayable:
/// when six actions are dispatched only from a `SettingsConnector` no file
/// constructs, the reason they are dead is the connector, not the six one at
/// a time. `FlowReader` walks the same composition to find a page's regions,
/// but only down from `@RoutePage` connectors, which leaves out everything
/// outside the routed tree.
///
/// Runs after everything that makes a node, and matches on the class name
/// rather than on a resolved import: a builder is any file at all, and the
/// one that constructs the app's root widget is not itself a connector.
///
/// **A construction behind a function call counts, one hop away.** A
/// connector shown as a dialog is constructed in one place — the
/// `openSettings(context)` its own file declares — and every screen that
/// opens it calls that function. Read as constructions alone, the connector's
/// one builder would be its own file, which is not a builder of it, and the
/// verdict "no file constructs it" about a screen three regions open. So a
/// file that calls a function some file it imports declares, and that
/// function constructs a connector, builds the connector. One hop, by name,
/// through an import: enough for the dialog idiom, and no guess about what
/// an unresolved name might be.
///
/// Services alongside connectors, for the same reason and by the same rule:
/// a dispatcher is constructed where the app wires its services, and one
/// nothing constructs is dead with every action only it dispatches.
void addComposition(GraphRead shared) {
  final GraphRead(:graph, :consumers) = shared;
  // By every public class the node's file declares, not by the node's name
  // alone. A node is named after its file's first public class, so a file
  // declaring `TabHeaderConnector` above `TabsConnector` is
  // `consumer:TabHeaderConnector` — and matched by name, the page
  // constructing `TabsConnector` would match no node. A construction of any
  // class in the file is a construction of what the file is.
  final connectorNodes = <String, String>{};
  for (final n in graph.nodes) {
    if (n.kind != NodeKind.consumer && n.kind != NodeKind.service) {
      continue;
    }
    connectorNodes[n.name] = n.id;
    final file = n.file;
    if (file == null) {
      continue;
    }
    for (final cls in classesIn(shared.consumerAt(File(file)).unit)) {
      final name = cls.namePart.typeName.lexeme;
      if (!name.startsWith('_')) {
        connectorNodes.putIfAbsent(name, () => n.id);
      }
    }
  }
  for (final consumer in consumers.values) {
    final built = {...consumer.builds};
    for (final path in consumer.imports) {
      final imported = consumers[path];
      if (imported == null) {
        continue;
      }
      for (final MapEntry(key: fn, value: names) in imported.builders.entries) {
        if (consumer.calls.contains(fn)) {
          built.addAll(names);
        }
      }
    }
    if (built.isEmpty) {
      continue;
    }

    // Only to nodes that already exist: constructing something frx does not
    // model is not evidence of anything.
    final targets = {
      for (final name in built) ?connectorNodes[name],
    };
    if (targets.isEmpty) {
      continue;
    }

    // A builder with no artifact of its own — the `run_env.dart` that wraps
    // the root widget. It gets a node so the construction can be recorded;
    // the dead-connector rule looks only at names ending in `Connector`, so
    // giving one to a plain file cannot put it on that list.
    final from = graph.nodeFor(consumer.file, consumer.unit);
    for (final to in targets) {
      if (to == from) {
        continue;
      }
      graph.addEdge(GraphEdge(from: from, to: to, kind: EdgeKind.builds));
    }
  }
}
