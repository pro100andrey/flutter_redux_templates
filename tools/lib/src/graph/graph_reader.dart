import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../flow/action_index.dart';
import '../flow/connector_visitor.dart';
import '../flow/flow_model.dart';
import '../flow/flow_reader.dart';
import '../flow/route_map.dart';
import '../model/placement.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../redux/state_source.dart';
import '../util/text_search.dart';
import '../workspace/frx_workspace.dart';
import 'graph_builder.dart';
import 'graph_model.dart';
import 'persistor_reader.dart';
import 'selector_reader.dart';
import 'selector_uses.dart';
import 'state_reads.dart';

export 'selector_uses.dart' show facadesIn, selectorUsesIn;

/// Joins every reader frx already has into one [AppGraph].
///
/// The readers each answer a narrow question — what does this page do, what
/// routes exist, what is composed into AppState. Answering "who can change
/// `session.token`" needs them joined, and joining them raises two problems
/// this class exists to solve:
///
/// * **Identity.** A `PageFlow` keys actions by class name, which is
///   unambiguous *within* one page because it was resolved through that
///   connector's imports. Globally it is not: this repo has three
///   `SetEmailAction`s. Node ids are therefore qualified with the owning
///   substate, derived from the file path — which leaves `frx flow --json`
///   untouched.
/// * **Coverage.** Walking connectors finds only what a screen dispatches. An
///   action dispatched by a service dispatcher, or by another action, would
///   read as dispatched by nobody.
class GraphReader {
  GraphReader(this.workspace);

  final FrxWorkspace workspace;

  AppGraph read() => inSourceIndex(() => _GraphRead(workspace).run());
}

/// One read: the passes, in the order that lets each attribute an edge more
/// precisely than the one after it, over the state they share.
class _GraphRead {
  _GraphRead(this.workspace);

  final FrxWorkspace workspace;
  final graph = GraphBuilder();

  late final appState = AppStateSource.of(workspace);
  late final List<Substate> substates = appState.readSubstates();
  late final flowReader = FlowReader(
    workspace,
    composed: {for (final s in substates) s.field},
  );
  late final ActionIndex actions = flowReader.actionIndex;

  /// Every Dart file of the app's own packages, by canonical path, in listing
  /// order — each read once however many passes ask.
  late final Map<String, _Consumer> consumers = {
    for (final dir in [
      workspace.appLib,
      workspace.businessLib,
      workspace.uiLib,
    ])
      for (final file in sourceIndex.filesUnder(dir))
        sourceIndex.keyOf(file.path): _Consumer(file, flowReader),
  };

  AppGraph run() {
    _addSubstates();
    _addActions();
    _addCascades();
    _addPages();
    _addServices();
    _addPersistor();
    _addStrayDispatches();
    _addSelectors();
    _addStateReads();
    _addComposition();
    _addMisplacedSelectors();
    _addUnparsed();
    return graph.build();
  }

  // ---- substates ----------------------------------------------------
  void _addSubstates() {
    for (final s in substates) {
      // Non-…State framework fields (async_redux's `wait`) have no folder
      // of ours — same rule `list-substates` applies to its `file` column.
      final file = s.isSubstate
          ? SubstateArtifact.parse(s.field).stateFile(appState.reduxDir)
          : null;
      graph.addNode(
        GraphNode(
          id: NodeId.substate(s.field),
          kind: NodeKind.substate,
          name: s.field,
          file: file?.path,
          fields: {'type': s.type},
          // The slice's own fields, off its state class, so a focus on
          // `console.seq` can be refused when there is no such field —
          // rather than answered with whatever touches the whole slice,
          // which reads as "only the persistor" about a typo.
          stateFields: file != null && sourceIndex.exists(file.path)
              ? StateSource(file).fieldNames(className: s.type)
              : null,
        ),
      );
    }
  }

  // ---- actions ------------------------------------------------------
  void _addActions() {
    for (final a in actions.all) {
      // An action's substate is the folder it sits in, and nothing about the
      // folder says `AppState` still composes it. Named after a substate no
      // consumer can find, the node would fold its edges onto a row that is
      // not there. It stays, since the file is real and something may
      // dispatch it, but it belongs to no substate, and the gap says what
      // happened: the doctor's own orphan finding, in the graph.
      final composed = graph.hasSubstate(a.substate);
      graph.addNode(_actionNode(a, composed: composed));
      // The file is owned by its main action alone. A file holding several
      // is swept once for what it reads, and the sweep attributes by file —
      // so the file's name is the owner, and the others are reached by class
      // where a pass can tell classes apart.
      if (a.isMain) {
        graph.own(a.file, a.id);
      }
      if (!composed) {
        graph.unresolved.add(
          Unresolved(
            kind: .orphanSubstate,
            owner: a.id,
            at: a.file,
            expr: a.info.className,
            why:
                'declared under redux/${a.substate}/, which AppState does '
                'not compose — an orphan folder. `frx doctor --fix` removes '
                'it; `frx add-substate ${a.substate}` wires it in.',
          ),
        );
        continue;
      }
      // One edge per write, labelled with the place written.
      for (final w in a.info.writes) {
        if (!graph.hasSubstate(w.substate)) {
          continue;
        }
        graph.addEdge(
          GraphEdge(
            from: a.id,
            to: NodeId.substate(w.substate),
            kind: .writes,
            via: w.label,
          ),
        );
      }
    }
  }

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
  void _dispatchEdges(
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

  // ---- cascades: an action dispatching another ----------------------
  void _addCascades() {
    for (final a in actions.all) {
      _dispatchEdges(a.id, a.info.dispatches, a.imports, a.file);
    }
  }

  // ---- pages, navigation, and what a screen dispatches ---------------
  void _addPages() {
    final map = RouteMapReader(workspace, reader: flowReader).read();
    for (final page in map.pages) {
      final id = NodeId.page(page.page);
      graph.addNode(
        GraphNode(
          id: id,
          kind: NodeKind.page,
          name: page.page,
          file: page.connectorFile,
          fields: {
            'route': page.routeType,
            'pageClass': page.pageClass,
            if (page.path != null) 'path': page.path,
            if (page.parent != null) 'parent': page.parent,
            'initial': page.initial,
            'public': page.public,
          },
        ),
      );

      final connectorFile = page.connectorFile;
      if (connectorFile != null) {
        graph.own(connectorFile, id);
      } else {
        graph.unresolved.add(
          Unresolved(
            kind: .routeConnector,
            owner: id,
            at: page.routeType,
            why:
                'the route is registered but has no connector file, so nothing '
                'it dispatches or navigates to could be read',
          ),
        );
      }
    }

    for (final e in map.edges) {
      final from = NodeId.page(e.from);
      final to = e.to;
      if (to == null) {
        graph.unresolved.add(
          Unresolved(
            kind: .popDestination,
            owner: from,
            at: from,
            expr: e.expr,
            why: e.kind == .pop
                ? 'pop with no single pusher — the destination is whatever is '
                      'on the stack, which the source does not state'
                : 'navigation target is not a literal route',
          ),
        );
        continue;
      }
      graph.addEdge(
        GraphEdge(
          from: from,
          to: NodeId.page(to),
          kind: .navigates,
          via: e.via,
          condition: e.condition,
          inferred: e.inferred,
        ),
      );
    }

    for (final entry in map.flows.entries) {
      final flow = entry.value;
      final id = NodeId.page(entry.key);
      for (final useCase in flow.useCases) {
        // Resolved against the file that holds the dispatch, as the page walk
        // resolved it — a use case on a region against the region's imports —
        // and the gap reported there: the page's own file has no such line.
        final file = flow.regionFiles[useCase.owner] ?? flow.connectorFile;
        final at = file ?? id;
        final imports = file == null
            ? const <String, File>{}
            : flowReader.dispatchesIn(File(file)).actionFiles;
        _dispatchEdges(id, useCase.steps, imports, at, via: useCase.label);
      }
    }
  }

  // ---- services ------------------------------------------------------
  void _addServices() {
    for (final file in sourceIndex.filesUnder(workspace.businessServices)) {
      final read = flowReader.dispatchesIn(file);
      if (read.steps.isEmpty) {
        continue;
      }

      final name = artifactNameIn(_consumerAt(file).unit, file);
      final id = NodeId.service(name);
      graph
        ..addNode(
          GraphNode(
            id: id,
            kind: NodeKind.service,
            name: name,
            file: file.path,
          ),
        )
        ..own(file.path, id);
      _dispatchEdges(id, read.steps, read.actionFiles, file.path);
    }
  }

  // ---- the persistor ---------------------------------------------------
  // Searched by superclass rather than by a fixed path, so renaming the file
  // does not quietly drop it — the whole reason it is here is that its writes
  // were invisible. The string check keeps that generality cheap: every other
  // file under business/lib is rejected without being parsed.
  void _addPersistor() {
    for (final file in sourceIndex.filesUnder(workspace.businessLib)) {
      final unit = sourceIndex.unitIf(file, (s) => holdsWord(s, 'Persistor'));
      if (unit == null) {
        continue;
      }
      final persistor = persistorIn(unit);
      if (persistor == null) {
        continue;
      }
      final id = NodeId.persistor(persistor.className);
      graph
        ..addNode(
          GraphNode(
            id: id,
            kind: NodeKind.persistor,
            name: persistor.className,
            file: file.path,
          ),
        )
        // Owned, so no sweep makes a consumer node for this file: read as a
        // consumer, what `persistDifference` compares to save it counted as
        // a use, and every persisted field stayed alive.
        ..own(file.path, id);
      for (final (fields, kind) in [
        (persistor.restores, EdgeKind.restores),
        (persistor.reads, EdgeKind.reads),
      ]) {
        for (final field in fields) {
          if (!graph.hasSubstate(field)) {
            continue;
          }
          graph.addEdge(
            GraphEdge(from: id, to: NodeId.substate(field), kind: kind),
          );
        }
      }
    }
  }

  // ---- dispatches from everywhere else ---------------------------------
  // The sweep of every Dart file of the app's own packages the selector pass
  // makes, for the same reason: a dispatch is a dispatch whether or not frx
  // models the dispatcher. The page walk turns a dispatch into an edge only
  // where it is written in a `_Vm(...)` argument, and three ordinary shapes
  // fall outside that:
  //
  //   * `onInit: (store) => store.dispatch(LoadX())` on the `StoreConnector`,
  //     which belongs to no interaction and so to no view-model field;
  //   * a callback built in `builder:` rather than in `_Vm(...)`;
  //   * every connector no route registers — the walk starts at `@RoutePage`
  //     connectors, so a tree rooted in `MaterialApp.builder` is never
  //     entered.
  //
  // Unswept, each action dispatched that way would sit on the orphan list —
  // the one place frx says "you can delete this" — beside the line that
  // dispatches it.
  //
  // Additive, and deliberately after everything that attributes an edge more
  // precisely: a flow edge carries the interaction it belongs to
  // (`via onSubmit`), and this pass must not shadow one with a bare
  // duplicate. So it fills gaps only — a pair already linked is left as the
  // richer edge.
  void _addStrayDispatches() {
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
    for (final consumer in consumers.values) {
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

  // ---- selectors -------------------------------------------------------
  /// The `Select<Pascal>` extension types in `selectors.dart`.
  ///
  /// Selectors are what makes deleting an action break something far away:
  /// `isWaitingForType<ForgotPasswordAction>()` names the class with no import
  /// of its own to follow, so nothing else in the graph records the reference.
  void _addSelectors() {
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
    for (final consumer in consumers.values) {
      if (consumer.path == facade) {
        continue; // the facade itself
      }
      final facades = facadesIn(consumer.unit);
      _attribute(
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

  /// Emits what [read] finds in [consumer]'s file, from the node each part
  /// of the file belongs to.
  ///
  /// A file holding several actions is read class by class, so a read inside
  /// `CloseTaskAction` is its own and not `OpenTaskAction`'s. Whatever sits
  /// outside every action class — a helper function — stays with the file's
  /// main action, which owns the file; a file with no action is read whole,
  /// from the node that owns it or the consumer node made for it.
  void _attribute<T>(
    _Consumer consumer,
    Set<T> Function(AstNode) read,
    void Function(String from, T found) emit,
  ) {
    final unit = consumer.unit;
    final whole = read(unit);
    if (whole.isEmpty) {
      return;
    }

    final inFile = actions.inFile(consumer.file);
    final attributed = <T>{};
    if (inFile.length > 1) {
      for (final a in inFile) {
        final decl = classNamed(unit, a.className);
        if (decl == null) {
          continue;
        }
        for (final found in read(decl)) {
          attributed.add(found);
          emit(a.id, found);
        }
      }
    }

    final rest = whole.difference(attributed);
    if (rest.isEmpty) {
      return;
    }
    final from = graph.nodeFor(consumer.file, unit);
    for (final found in rest) {
      emit(from, found);
    }
  }

  // ---- direct reads of the state ---------------------------------------
  // `state.console.projectId` in a reducer, `store.state.session` in an
  // `onInit` — the shape a selector body reads, anywhere else. Without these
  // edges "what breaks if I touch `console.seq`" misses the reducer reading
  // it, and a selector on the dead list sits beside a reducer reading the same
  // field with no way to say "dead selector, live field".
  //
  // `app/` and `business/` only: `ui` has no store to reach. The facade is
  // skipped because its reads are the selectors' own, drawn above. By name —
  // a receiver spelled `state` — and by whether `AppState` composes what
  // follows it; a local called `state` with a field that happens to share a
  // substate's name would be counted, and has not been met.
  //
  // A selector declared outside the facade reads state the same way, and is
  // skipped: it is a blind spot the pass below declares, and an edge from it
  // would make the misplacement look like ordinary wiring.
  void _addStateReads() {
    final facade = sourceIndex.keyOf(workspace.selectorsFile.path);
    final ui = sourceIndex.keyOf(workspace.uiLib.path);
    for (final consumer in consumers.values) {
      final owner = graph.ownerOf(consumer.path);
      if (consumer.path == facade ||
          p.isWithin(ui, consumer.path) ||
          misplacedSelectorFiles.contains(consumer.path) ||
          // Read by its own reader, which knows `persistDifference` compares
          // slices to save them. Swept again here, `newState.session.token`
          // would read as a use of the field.
          (owner != null && graph.node(owner)?.kind == NodeKind.persistor)) {
        continue;
      }
      _attribute(
        consumer,
        (node) => {
          for (final r in stateReadsIn(node))
            if (graph.hasSubstate(r.substate)) r,
        },
        (from, r) => graph.addEdge(
          GraphEdge(
            from: from,
            to: NodeId.substate(r.substate),
            kind: .reads,
            via: r.label,
          ),
        ),
      );
    }
  }

  // ---- how the screens are composed ------------------------------------
  // Which connector builds which, so "nothing builds this one" is sayable:
  // when six actions are dispatched only from a `SettingsConnector` no file
  // constructs, the reason they are dead is the connector, not the six one at
  // a time. `FlowReader` walks the same composition to find a page's regions,
  // but only down from `@RoutePage` connectors, which leaves out everything
  // outside the routed tree.
  //
  // Runs after everything that makes a node, and matches on the class name
  // rather than on a resolved import: a builder is any file at all, and the
  // one that constructs the app's root widget is not itself a connector.
  //
  // **A construction behind a function call counts, one hop away.** A
  // connector shown as a dialog is constructed in one place — the
  // `openSettings(context)` its own file declares — and every screen that
  // opens it calls that function. Read as constructions alone, the connector's
  // one builder would be its own file, which is not a builder of it, and the
  // verdict "no file constructs it" about a screen three regions open. So a
  // file that calls a function some file it imports declares, and that
  // function constructs a connector, builds the connector. One hop, by name,
  // through an import: enough for the dialog idiom, and no guess about what
  // an unresolved name might be.
  //
  // Services alongside connectors, for the same reason and by the same rule:
  // a dispatcher is constructed where the app wires its services, and one
  // nothing constructs is dead with every action only it dispatches.
  void _addComposition() {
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
      for (final cls in classesIn(_consumerAt(File(file)).unit)) {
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
        for (final MapEntry(key: fn, value: names)
            in imported.builders.entries) {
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

  // ---- selectors declared outside the facade ---------------------------
  // The graph reads selector *declarations* from `selectors.dart` and nothing
  // else, while the placement rules sweep all three lib trees for them. A
  // hand-written selector outside the facade, reported by the audit, would be
  // absent here: no node, no edges, and the selectors it reads counted as
  // read by nobody — a false "nothing reads this" in the dead-selector
  // analysis, the one place frx says "you can delete this".
  //
  // An unresolved entry rather than a node, because both halves matter. The
  // false reading goes away, since the selector is no longer absent. And the
  // misplacement is not dressed up as ordinary wiring: an unresolved entry is
  // a blind spot being declared, not a link being drawn.
  //
  // Asked of the module the audit asks, so the two cannot disagree about what
  // a selector is or where it may live — but *not* honouring `.frxrc`: a
  // project silencing the placement rule has said the file may stay there,
  // not that frx can now follow it.
  late final List<PlacementFinding> misplacedSelectors = placementFindings(
    workspace,
    only: const {PlacementRule.selectorOutsideFacade},
  );

  late final Set<String> misplacedSelectorFiles = {
    for (final f in misplacedSelectors) sourceIndex.keyOf(f.file),
  };

  void _addMisplacedSelectors() {
    for (final finding in misplacedSelectors) {
      final rel = workspace.rel(finding.file);
      graph.unresolved.add(
        Unresolved(
          kind: .misplacedSelector,
          owner: 'file:$rel',
          at: finding.file,
          why:
              '$rel declares a selector outside the facade. frx reads selector '
              'declarations from selectors.dart only, so what this one reads '
              'and who reads it are both unknown here — move it to the facade '
              'and the graph can follow it.',
        ),
      );
    }
  }

  // ---- what the analyzer had to guess at -------------------------------
  // Last, so it covers every file the passes above reached. The reader tier
  // is tolerant of unparseable source on purpose — one broken file must not
  // take a whole read down — and a silent tolerance is worse than a crash: a
  // node built from a recovered tree answers confidently, and nothing would
  // say which answers came from a file that does not compile.
  //
  // Owned by the file rather than by a node: the gap is not in one edge, it
  // is in everything read from there. A focused view drops it, which is the
  // right trade — attributing it to whichever node happened to be nearby
  // would say the gap is somewhere it is not.
  void _addUnparsed() {
    for (final file in sourceIndex.recovered) {
      final rel = workspace.rel(file.path);
      graph.unresolved.add(
        Unresolved(
          kind: .unparsedFile,
          why:
              '$rel does not parse. What frx says about it was read off the '
              'tree the analyzer recovered, so nodes and edges from this file '
              'may be missing or invented — fix the syntax error and re-read.',
          owner: 'file:$rel',
          at: file.path,
        ),
      );
    }
  }

  /// The consumer entry for [file], so a file listed from a subdirectory of
  /// the app's packages shares the sweep's reading of it rather than being
  /// read again on its own.
  _Consumer _consumerAt(File file) =>
      consumers[sourceIndex.keyOf(file.path)] ?? _Consumer(file, flowReader);
}

/// One Dart file of the app's own packages, and what the passes ask of it.
///
/// Three passes sweep the same files — for what they dispatch, for the
/// selectors they read, for the connectors they construct. Each fact is read
/// on first use and kept, so the passes share one reading of the file rather
/// than fetching its tree once per question. What it dispatches is the flow
/// reader's, which keeps it for the page walk too.
class _Consumer {
  _Consumer(this.file, this._reader);

  final File file;
  final FlowReader _reader;

  late final String path = sourceIndex.keyOf(file.path);
  late final CompilationUnit unit = sourceIndex.unitFor(file);
  late final Set<String> builds = constructedNamesIn(
    unit,
    suffixes: const {'Connector', 'Dispatcher'},
  );

  /// The functions this file declares that construct a connector, and the
  /// names this file calls — the two halves of a construction reached through
  /// a call, see `_addComposition`.
  late final Map<String, Set<String>> builders = connectorBuildersIn(unit);
  late final Set<String> calls = callNamesIn(unit);

  /// The files this one imports, by canonical path, for the files frx read.
  late final Set<String> imports = _reader.importedFilesOf(unit, file.parent);
}

/// An action's node id, spelled where every id is: the index names the
/// action, and `flow/` sits below the graph and cannot spell one.
extension on GraphAction {
  String get id => NodeId.action(name);
}

/// The node for [a] — under the substate its folder names when `AppState`
/// [composed] it, else under none.
GraphNode _actionNode(GraphAction a, {required bool composed}) => GraphNode(
  id: a.id,
  kind: NodeKind.action,
  name: a.info.className,
  substate: composed ? a.substate : null,
  file: a.file,
  line: a.sharesFile ? a.info.line : null,
  column: a.sharesFile ? a.info.column : null,
  fields: {
    if (a.info.mixins.isNotEmpty) 'mixins': a.info.mixins,
    'isAsync': a.info.isAsync,
    if (a.info.throwsUserException) 'throwsUserException': true,
  },
);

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
