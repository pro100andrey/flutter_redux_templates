import 'package:args/args.dart';

import '../engine/changeset.dart';
import '../model/artifact_files.dart';
import '../model/artifact_name.dart';
import '../model/widget_artifact.dart';
import '../scaffold/artifact_templates.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import 'writing_command.dart';

/// Scaffolds a `StoreConnector` for a dumb widget that already exists.
///
/// The connector pairs with `frx add-widget <name>`: it imports the file that
/// command wrote, wherever `--dir` put it, and builds the class in it. For a
/// *page* connector + route wiring, use `frx add-page` instead.
class AddConnectorCommand extends WritingCommand {
  @override
  String get name => 'add-connector';

  @override
  String get description => 'Scaffold a StoreConnector for a ui widget.';

  @override
  String get invocation => 'frx add-connector <name>';

  @override
  List<String> get aliases => ['ac'];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final typed = requireName(results);
    // See [ArtifactName]: `Toolbar` and `ToolbarConnector` are one artifact.
    final name = ArtifactName.connectorStem(typed);
    final widget = _requireWidget(repo, name);

    return WritePlan(
      changes: Changeset([
        WriteFile(
          connectorFile(repo, typed),
          ArtifactTemplates.connector(name, widget),
        ),
      ]),
      header:
          'Connector "${name.pascal}Connector"  '
          '(builds ${widget.className}, ${widget.shown})',
    );
  }

  /// The widget [name] connects, found by [locateWidget] — the lookup
  /// `remove --kind widget` uses, so a name that removes a widget is the name
  /// that connects it.
  ///
  /// Refused rather than guessed when there is none: the connector's import
  /// and its constructor call are both read off the file, and without one
  /// there is nothing to read them off — a connector importing a path nobody
  /// wrote is a file that cannot compile, however plausible the path.
  LocatedWidget _requireWidget(FrxWorkspace repo, Casing name) {
    final hits = locateWidget(repo, name);
    if (hits.isEmpty) {
      final dirs = repo.widgetDirs();
      refuse(
        'No widget named "${name.pascal}" under ui/lib/ — a connector builds a '
        'widget that exists. Scaffold it first, then run this again:\n'
        '  frx add-widget ${name.snake} --dir <folder> [-k <kind>]\n'
        '${dirs.isEmpty ? '' : 'Folders in use: ${dirs.join(', ')}.'}',
      );
    }
    if (hits.length > 1) {
      final named = [for (final h in hits) '${h.className} (${h.shown})']
        ..sort();
      refuse(
        '"${name.pascal}" names ${hits.length} widgets — ${named.join(', ')}. '
        'Re-run with the class of the one to connect.',
      );
    }
    return hits.single;
  }
}
