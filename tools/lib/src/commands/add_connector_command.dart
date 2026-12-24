import 'package:args/args.dart';

import '../engine/changeset.dart';
import '../model/artifact_files.dart';
import '../model/artifact_name.dart';
import '../model/widget_artifact.dart';
import '../scaffold/connector_scaffold.dart';
import '../util/casing.dart';
import '../util/console.dart';
import '../workspace/frx_workspace.dart';
import 'writing_command.dart';

/// Scaffolds a `StoreConnector` for a dumb widget that already exists.
///
/// It imports the file the widget is in, wherever `--dir` put it, and passes
/// what the widget's constructor takes through a `_Vm` of its own. For a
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
    final (typed, widget) = _target(repo, results);
    // See [ArtifactName]: `Toolbar` and `ToolbarConnector` are one artifact.
    final name = ArtifactName.connectorStem(typed);

    final connector = ConnectorScaffold.read(repo, name, widget);

    return WritePlan(
      changes: Changeset([
        WriteFile(connectorFile(repo, typed), connector.source()),
      ]),
      header:
          'Connector "${connector.className}"  '
          '(builds ${widget.className}, ${widget.shown})',
      narrate: connector.fields.isEmpty
          ? null
          : () => console.out.writeln(
              '  Left to you, in fromStore: where '
              '${connector.fieldNames.join(', ')} '
              '${connector.fields.length == 1 ? 'comes' : 'come'} from.',
            ),
    );
  }

  /// The name the connector is called by and the widget it builds.
  ///
  /// A `<folder>/<file>` argument names the widget outright, and the connector
  /// is named after the class that file declares. Anything else is a name,
  /// which the connector keeps and which finds its widget through
  /// [_requireWidget].
  (Casing, LocatedWidget) _target(FrxWorkspace repo, ArgResults results) {
    final raw = requireArgs(results).single;
    if (!raw.contains('/') && !raw.contains(r'\')) {
      final typed = requireName(results);
      return (typed, _requireWidget(repo, ArtifactName.connectorStem(typed)));
    }

    final widget = locateWidgetAt(repo, raw);
    if (widget == null) {
      refuse(
        'No widget file at ui/lib/${raw.replaceFirst(RegExp('^ui/lib/'), '')}'
        '${raw.endsWith('.dart') ? '' : '.dart'} — a path names a folder '
        'under ui/lib/ and a file in it, e.g. inputs/pin_form_field.',
      );
    }
    final Casing typed;
    try {
      typed = Casing.parse(widget.className);
    } on FormatException catch (e) {
      refuse(
        'The widget in ${widget.shown} is ${widget.className}, which does not '
        'name a connector: ${e.message}.',
      );
    }
    requireWritable(typed, what: 'connector name');
    return (typed, widget);
  }

  /// The widget [name] connects, found by [locateWidget] — the lookup
  /// `remove --kind widget` uses, so a name that removes a widget is the name
  /// that connects it.
  ///
  /// Refused rather than guessed when there is none: the connector's import
  /// and its constructor call are both read off the file, and without one
  /// there is nothing to read them off — a connector importing a path nobody
  /// wrote is a file that cannot compile, however plausible the path.
  ///
  /// Several are a usage error, answered with the path of each: a name can
  /// be both one widget's class and another's stem, or the same file can sit
  /// in two folders, and then no name picks one where a path does.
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
      final paths = [for (final h in hits) h.path]..sort();
      final named = [for (final h in hits) '${h.className} (${h.shown})']
        ..sort();
      usageException(
        '"${name.pascal}" names ${hits.length} widgets — ${named.join(', ')}. '
        'Name the one to connect by its folder and file:\n'
        '${[for (final path in paths) '  frx add-connector $path'].join('\n')}',
      );
    }
    return hits.single;
  }
}
