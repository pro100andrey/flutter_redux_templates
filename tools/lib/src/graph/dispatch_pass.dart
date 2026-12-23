/// The passes that draw `dispatches` edges: from a set of dispatch steps,
/// from one action to another, and from any file no earlier pass read them
/// off.
library;

import 'dart:io';

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../flow/action_index.dart';
import '../flow/flow_model.dart';
import '../flow/flow_reader.dart';
import '../workspace/frx_workspace.dart';
import 'graph_builder.dart';
import 'graph_model.dart';
import 'graph_read.dart';

/// Turns dispatches into edges, and says once each what it could not resolve.
class DispatchPass {
  DispatchPass(this.shared);

  final GraphRead shared;

  FrxWorkspace get workspace => shared.workspace;
  GraphBuilder get graph => shared.graph;
  ActionIndex get actions => shared.actions;
  FlowReader get flowReader => shared.flowReader;

  /// Resolves a dispatched action to a node id, adding a placeholder node
  /// plus an [Unresolved] note when it cannot be pinned to a class in a file.
  ///
  /// [file] is where the dispatcher's imports say the class lives, when they
  /// say, and [at] the dispatcher's own file — see [ActionIndex.resolve].
  ///
  /// [owner] is the node whose reading hit the gap — what makes the note
  /// attributable to a subgraph rather than only to the whole project.
  ///
  /// Null for an [DispatchStep.opaque] step, which names no class to draw an
  /// edge to — only the gap is recorded, see [_opaqueDispatch].
  ({String id, bool inferred})? _dispatchTarget(
    DispatchStep step,
    File? file,
    String at, {
    required String owner,
  }) {
    final className = step.className;
    if (step.opaque || className == null) {
      _opaqueDispatch(step, at, owner: owner);
      return null;
    }
    if (actions.resolve(className, imported: file, dispatcher: File(at))
        case final known?) {
      return (id: known.action.id, inferred: known.inferred);
    }
    final id = NodeId.action(className);
    graph
      ..addNode(
        GraphNode(
          id: id,
          kind: NodeKind.action,
          name: className,
          resolved: false,
        ),
      )
      ..unresolved.add(
        Unresolved(
          kind: .dispatchTarget,
          owner: owner,
          at: at,
          expr: step.target,
          why: _whyUnmodelled(className, file, at),
        ),
      );
    return (id: id, inferred: false);
  }

  /// Why a dispatch of [className] — imported from [file] when an import
  /// says, dispatched at [at] — names no action the graph models.
  String _whyUnmodelled(String className, File? file, String at) {
    // Declared right here, and still not an action frx can model: every
    // class in an action file is read, so what is left is a class the reader
    // does not take for one.
    if (_declaredIn(at, className)) {
      return 'declared in this file, but not read as an action — it extends '
          'nothing ending in `Action`, is not named `…Action`, or is abstract';
    }
    // The import said where it is, and that is the answer: the page walk
    // reads the action there, and a same-named one elsewhere is not it.
    if (file != null) {
      final rel = workspace.rel(file.path, posix: true);
      return actions.holds(file)
          ? '$rel declares it, but not as an action — it extends nothing '
                'ending in `Action`, is not named `…Action`, or is abstract'
          : 'imported from $rel, outside the actions/ folder of every '
                'substate — the graph has a node for the actions there only';
    }
    return 'dispatched, but no imported `*_action.dart` (nor a barrel '
        're-exporting one) declares it, and no single action has that name — '
        'a factory, an alias, or one several substates declare';
  }

  /// Records a dispatch of a value frx cannot trace to a class —
  /// `dispatch(action)` with `action` a parameter — as the blind spot it is.
  ///
  /// Once per file and expression: the routed walk and the sweep of every
  /// file both meet a page's dispatches, and one gap is one entry. The walk
  /// runs first and names the page, which is the more useful owner.
  void _opaqueDispatch(DispatchStep step, String at, {required String owner}) {
    if (!_opaqueSeen.add('${sourceIndex.keyOf(at)}|${step.target}')) {
      return;
    }
    graph.unresolved.add(
      Unresolved(
        kind: .dispatchTarget,
        owner: owner,
        at: at,
        expr: step.target,
        why:
            'dispatches a value rather than a construction — a parameter, a '
            'field or a call result — so which action it is cannot be read '
            'here; whatever it holds may be dispatched from this file',
      ),
    );
  }

  final _opaqueSeen = <String>{};

  /// One `dispatches` edge from [from] per step that dispatches an action,
  /// each resolved against [imports] — the action files [at], the file
  /// holding the dispatches, imports. Navigation is the route map's.
  void addEdges(
    String from,
    Iterable<DispatchStep> steps,
    Map<String, File> imports,
    String at, {
    String? via,
  }) {
    for (final step in steps) {
      if (step.isNavigation) {
        continue;
      }
      final to = _dispatchTarget(
        step,
        imports[step.importedName],
        at,
        owner: from,
      );
      if (to == null) {
        continue;
      }
      graph.addEdge(
        GraphEdge(
          from: from,
          to: to.id,
          inferred: to.inferred,
          kind: .dispatches,
          via: via,
          condition: step.condition,
        ),
      );
    }
  }

  void addCascades() {
    for (final a in actions.all) {
      addEdges(a.id, a.info.dispatches, a.imports, a.file);
    }
  }

  /// The sweep of every Dart file of the app's own packages the selector pass
  /// makes, for the same reason: a dispatch is a dispatch whether or not frx
  /// models the dispatcher. The page walk turns a dispatch into an edge only
  /// where it is written in a `_Vm(...)` argument, and three ordinary shapes
  /// fall outside that:
  ///
  ///   * `onInit: (store) => store.dispatch(LoadX())` on the `StoreConnector`,
  ///     which belongs to no interaction and so to no view-model field;
  ///   * a callback built in `builder:` rather than in `_Vm(...)`;
  ///   * every connector no route registers — the walk starts at `@RoutePage`
  ///     connectors, so a tree rooted in `MaterialApp.builder` is never
  ///     entered.
  ///
  /// Unswept, each action dispatched that way would sit on the orphan list —
  /// the one place frx says "you can delete this" — beside the line that
  /// dispatches it.
  ///
  /// Additive, and deliberately after everything that attributes an edge more
  /// precisely: a flow edge carries the interaction it belongs to
  /// (`via onSubmit`), and this pass must not shadow one with a bare
  /// duplicate. So it fills gaps only — a pair already linked is left as the
  /// richer edge.
  void addStray() {
    final linked = {
      for (final e in graph.edges)
        if (e.kind == EdgeKind.dispatches) '${e.from}|${e.to}',
    };

    // **Resolve-or-skip, unlike every other pass here.** The others call
    // [_dispatchTarget], which invents a placeholder node and an `unresolved`
    // note for a name it cannot pin to a file. From a sweep of every file that
    // reports one unresolvable factory once per file calling it, and raises
    // async_redux's own `WaitAction.add` — which the template's
    // `WaitingAction` mixin dispatches — as a project action. Naming what a
    // dispatch could not be resolved to is the routed walk's job; this pass
    // exists to stop an action frx *does* model from being called
    // unreachable, so an edge it cannot draw to a known action is an edge it
    // has no business inventing.
    for (final consumer in shared.consumers.values) {
      // An action file's dispatches are the cascades, read class by class
      // above. Swept here as a file, they would all land on the file's main
      // action — the blend the per-class read exists to undo.
      if (actions.inFile(consumer.file).isNotEmpty) {
        continue;
      }
      final read = flowReader.dispatchesIn(consumer.file);
      if (read.steps.isEmpty) {
        continue;
      }

      final targets = <String, bool>{};
      for (final step in read.steps) {
        if (step.isNavigation) {
          continue;
        }
        // The one gap this pass does report: a dispatched value has no class
        // to resolve or skip, and the routed walk never sees one written
        // outside a `_Vm(...)`. Left silent, whatever it holds would read as
        // an orphan with no word of why.
        final className = step.className;
        if (step.opaque || className == null) {
          _opaqueDispatch(
            step,
            consumer.file.path,
            owner: graph.nodeFor(consumer.file, consumer.unit),
          );
          continue;
        }
        final known = actions.resolve(
          className,
          imported: read.actionFiles[step.importedName],
          dispatcher: consumer.file,
        );
        if (known != null) {
          // Read through an import beats inferred by name, whichever came
          // first.
          targets[known.action.id] =
              (targets[known.action.id] ?? true) && known.inferred;
        }
      }
      if (targets.isEmpty) {
        continue;
      }

      final from = graph.nodeFor(consumer.file, consumer.unit);
      for (final MapEntry(key: to, value: inferred) in targets.entries) {
        if (!linked.add('$from|$to')) {
          continue;
        }
        graph.addEdge(
          GraphEdge(
            from: from,
            to: to,
            kind: EdgeKind.dispatches,
            inferred: inferred,
          ),
        );
      }
    }
  }
}

/// Whether the file at [path] declares a class called [className].
///
/// `at` is a file path for every caller that has one and a node id for the one
/// that does not, so this answers false rather than throwing on the latter.
bool _declaredIn(String path, String className) {
  final file = File(path);
  if (!sourceIndex.exists(file.path)) {
    return false;
  }
  return classNamed(sourceIndex.unitFor(file), className) != null;
}
