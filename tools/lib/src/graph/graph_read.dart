/// What one read of the graph holds, and every pass works over: the workspace,
/// the graph so far, and each of the app's own files read once.
library;

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../flow/action_index.dart';
import '../flow/connector_visitor.dart';
import '../flow/flow_reader.dart';
import '../redux/app_state_source.dart';
import '../workspace/frx_workspace.dart';
import 'graph_builder.dart';
import 'graph_model.dart';

class GraphRead {
  GraphRead(this.workspace);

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
  late final Map<String, Consumer> consumers = {
    for (final dir in [
      workspace.appLib,
      workspace.businessLib,
      workspace.uiLib,
    ])
      for (final file in sourceIndex.filesUnder(dir))
        sourceIndex.keyOf(file.path): Consumer(file, flowReader),
  };

  /// Emits what [read] finds in [consumer]'s file, from the node each part
  /// of the file belongs to.
  ///
  /// A file holding several actions is read class by class, so a read inside
  /// `CloseTaskAction` is its own and not `OpenTaskAction`'s. Whatever sits
  /// outside every action class — a helper function — stays with the file's
  /// main action, which owns the file; a file with no action is read whole,
  /// from the node that owns it or the consumer node made for it.
  void attribute<T>(
    Consumer consumer,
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

  /// The consumer entry for [file], so a file listed from a subdirectory of
  /// the app's packages shares the sweep's reading of it rather than being
  /// read again on its own.
  Consumer consumerAt(File file) =>
      consumers[sourceIndex.keyOf(file.path)] ?? Consumer(file, flowReader);
}

/// One Dart file of the app's own packages, and what the passes ask of it.
///
/// Three passes sweep the same files — for what they dispatch, for the
/// selectors they read, for the connectors they construct. Each fact is read
/// on first use and kept, so the passes share one reading of the file rather
/// than fetching its tree once per question. What it dispatches is the flow
/// reader's, which keeps it for the page walk too.
class Consumer {
  Consumer(this.file, this._reader);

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
  /// a call, see `addComposition`.
  late final Map<String, Set<String>> builders = connectorBuildersIn(unit);
  late final Set<String> calls = callNamesIn(unit);

  /// The files this one imports, by canonical path, for the files frx read.
  late final Set<String> imports = _reader.imports.importedFilesOf(
    unit,
    file.parent,
  );
}

/// An action's node id, spelled where every id is: the index names the
/// action, and `flow/` sits below the graph and cannot spell one.
extension GraphActionId on GraphAction {
  String get id => NodeId.action(name);
}
