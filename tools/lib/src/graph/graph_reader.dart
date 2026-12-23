import 'dart:io';

import 'package:path/path.dart' as p;

import '../ast/source_index.dart';
import '../flow/action_index.dart';
import '../flow/flow_model.dart';
import '../flow/flow_reader.dart';
import '../flow/route_map.dart';
import '../model/placement.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../redux/state_source.dart';
import '../util/text_search.dart';
import '../workspace/frx_workspace.dart';
import 'composition_pass.dart';
import 'dispatch_pass.dart';
import 'graph_builder.dart';
import 'graph_model.dart';
import 'graph_read.dart';
import 'persistor_reader.dart';
import 'selector_pass.dart';
import 'state_reads.dart';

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

  AppGraph read() => inSourceIndex(() => _Passes(workspace).run());
}

/// One read: the passes, in the order that lets each attribute an edge more
/// precisely than the one after it, over the [GraphRead] they share.
class _Passes {
  _Passes(FrxWorkspace workspace) : shared = GraphRead(workspace);

  final GraphRead shared;
  late final dispatches = DispatchPass(shared);

  FrxWorkspace get workspace => shared.workspace;
  GraphBuilder get graph => shared.graph;
  List<Substate> get substates => shared.substates;
  FlowReader get flowReader => shared.flowReader;
  ActionIndex get actions => shared.actions;

  AppGraph run() {
    _addSubstates();
    _addActions();
    dispatches.addCascades();
    _addPages();
    _addServices();
    _addPersistor();
    dispatches.addStray();
    addSelectors(shared);
    _addStateReads();
    addComposition(shared);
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
          ? SubstateArtifact.parse(s.field).stateFile(shared.appState.reduxDir)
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
        dispatches.addEdges(id, useCase.steps, imports, at, via: useCase.label);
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

      final name = artifactNameIn(shared.consumerAt(file).unit, file);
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
      dispatches.addEdges(id, read.steps, read.actionFiles, file.path);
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
    for (final consumer in shared.consumers.values) {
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
      shared.attribute(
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
