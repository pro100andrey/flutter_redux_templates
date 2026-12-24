import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../engine/changeset.dart';
import '../model/widget_artifact.dart';
import '../scaffold/widget_scaffold.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import '../workspace/material_library.dart';
import 'writing_command.dart';

/// Scaffolds a widget in the `ui` package.
class AddWidgetCommand extends WritingCommand {
  @override
  void describeArgs(ArgParser parser) {
    parser
      ..addOption(
        'kind',
        abbr: 'k',
        allowed: WidgetKind.values.map((k) => k.name),
        defaultsTo: WidgetKind.view.name,
        help: 'What the widget takes in, and which primitive it wraps.',
        allowedHelp: const {
          'field': 'Takes a FieldVm; wraps InputFormField.',
          'choice': 'Takes a ChoiceVm; wraps ChoiceFormField.',
          'action': 'A labelled action; wraps Button.',
          'view': 'Draws a render model; the tap handler stays a parameter.',
          'container': 'Wraps other widgets; takes a child.',
        },
      )
      ..addOption(
        'dir',
        help:
            'Folder under ui/lib/ to write into, e.g. inputs or '
            'reader/composites. Required — a new name creates the folder. '
            '`frx list-widget-dirs` lists the ones in use.',
      );
  }

  @override
  String get name => 'add-widget';

  @override
  String get description => 'Scaffold a widget in the ui package.';

  @override
  String get invocation => 'frx add-widget <name> --dir <folder> [-k <kind>]';

  @override
  List<String> get aliases => ['aw'];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final name = requireName(results);
    final kind = WidgetKind.values.byName(results['kind'] as String);
    final dir = _requireDir(results['dir'] as String?, kind, repo);

    final scaffold = WidgetScaffold(
      WidgetArtifact(name, kind),
      dir: dir,
      material: MaterialLibrary.of(repo.uiLib.parent),
    );
    if (WidgetScaffold.referencedClasses(kind).contains(scaffold.className)) {
      usageException(
        'Invalid name "${name.snake}": a ${kind.name} widget is built from '
        '`${scaffold.className}`, and a class of that name would shadow it in '
        'its own file. Name it for what it shows — e.g. '
        '"${name.snake}_${kind == WidgetKind.container ? 'box' : 'tile'}".',
      );
    }
    final widgetFile = p.join(repo.uiLib.path, dir, scaffold.fileName);

    return WritePlan(
      changes: Changeset([WriteFile(widgetFile, scaffold.widget())]),
      header: 'Widget (${kind.name}) "${scaffold.className}"',
    );
  }

  /// The folder, validated. Required rather than defaulted: the old default
  /// filled `ui/lib/widgets/` with nothing — every real widget was placed by
  /// hand into a folder named for what it is.
  String _requireDir(String? value, WidgetKind kind, FrxWorkspace repo) {
    final raw = value?.trim();
    if (raw == null || raw.isEmpty) {
      final inUse = repo.widgetDirs();
      final home = kind.homeDir;
      usageException(
        'Missing --dir: name the folder under ui/lib/ to write into.\n'
        '${inUse.isEmpty ? '' : 'In use: ${inUse.join(', ')}.\n'}'
        '${home == null ? '' : 'A ${kind.name} usually lives in $home.\n'}'
        'A name that does not exist yet creates the folder.',
      );
    }
    final dir = FrxWorkspace.underUiLib(raw);
    if (_folderProblem(dir, kind, repo) case final problem?) {
      usageException(problem);
    }
    return dir;
  }

  /// Why [dir] cannot be the folder under `ui/lib/` a [kind] widget is
  /// written into, or null when it can.
  static String? _folderProblem(
    String dir,
    WidgetKind kind,
    FrxWorkspace repo,
  ) {
    final segments = dir.split('/');
    for (final segment in segments) {
      if (FrxWorkspace.notWidgetDirs.contains(segment)) {
        return '--dir "$dir" is not a widget folder. ${_whyNot(segment)}\n'
            'Name the folder the widget belongs in, e.g. '
            '${kind.homeDir ?? 'cards'}.';
      }
    }

    // What exists is targetable as it is named; only a folder about to be
    // created has to follow the convention — otherwise the editor's picker
    // would offer names (`myWidgets`) that this then refuses. So the longest
    // part of the path that is there is taken as it is.
    var there = segments.length;
    while (there > 0 && !_exists(repo, segments.take(there))) {
      there--;
    }
    final asked = [...segments.take(there)];
    for (final segment in segments.skip(there)) {
      // Each one a plain name, which also keeps `--dir ../../etc` out.
      try {
        asked.add(Casing.parse(segment).snake);
      } on FormatException catch (e) {
        return 'Invalid --dir "$dir": ${e.message}';
      }
    }
    final name = asked.join('/');
    if (name != dir) {
      return 'Invalid --dir "$dir": a new folder needs a lower_snake_case '
          'name (did you mean "$name"?).';
    }
    return null;
  }

  static bool _exists(FrxWorkspace repo, Iterable<String> segments) =>
      segments.every((s) => s.isNotEmpty && !s.startsWith('.')) &&
      Directory(p.joinAll([repo.uiLib.path, ...segments])).existsSync();

  static String _whyNot(String dir) => switch (dir) {
    'pages' => 'A page is scaffolded by `frx add-page`, which wires its route.',
    _ => 'It holds $dir, not widgets.',
  };
}
