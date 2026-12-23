import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;

import '../audit/check_file.dart';
import '../audit/finding.dart';
import '../audit/finding_line.dart';
import '../util/console.dart';
import '../util/exit_codes.dart';
import '../workspace/frx_workspace.dart';
import 'options.dart';

/// Whether the wiring of the files named is whole — and not a word when it is.
///
/// What an agent's hook runs after a write. The guard it replaces judged the
/// *edit*: it refused every one to a state file, a comment included, and read
/// shell commands with regular expressions to find the rest. This judges the
/// result, so any way of making it is fine, and only a half-made one is heard.
///
/// `doctor` answers for the project; this answers for a file, from the few
/// files it is wired to.
class CheckCommand extends Command<int> {
  CheckCommand() {
    argParser
      ..addFlag(
        'json',
        negatable: false,
        help: "Emit the findings as JSON, in `doctor --json`'s shape.",
      )
      ..addOption(
        'root',
        help: kRootHelp,
      );
  }

  @override
  String get name => 'check';

  @override
  String get description =>
      'Say whether the wiring of the given files is broken: a state field with '
      'no getter, a getter with no field, a state nothing composes. Silent, '
      'exit 0, when it is whole.';

  @override
  String get invocation => 'frx check <file>…';

  @override
  List<String> get aliases => ['ck'];

  @override
  Future<int> run() async {
    final results = argResults!;
    final files = results.rest;
    if (files.isEmpty) {
      usageException('Expected at least 1 argument: <file>….');
    }

    final root = results['root'] as String?;
    final repos = <String, FrxWorkspace>{};
    final found = <(FrxWorkspace, Finding)>[];
    // The state file and the facade each report a gap between them, and it is
    // one gap.
    final said = <String>{};
    for (final file in {for (final f in files) p.absolute(f)}) {
      final repo = FrxWorkspace.locate(startDir: root ?? _folderOf(file));
      final same = repos.putIfAbsent(repo.root.path, () => repo);
      for (final finding in checkFile(same, file)) {
        if (said.add('${finding.file}:${finding.line}:${finding.message}')) {
          found.add((same, finding));
        }
      }
    }

    if (results.flag('json')) {
      console.out.writeln(
        jsonEncode({
          'findings': [for (final (_, finding) in found) finding.toJson()],
        }),
      );
    } else {
      for (final (repo, finding) in found) {
        console.out.writeln(findingLine(repo, finding).trimLeft());
      }
    }
    return found.isEmpty ? 0 : exitFound;
  }

  /// The nearest folder of [file]'s that is there: a state file deleted by hand
  /// is a file worth checking, and may have taken its folder with it.
  static String _folderOf(String file) {
    var folder = Directory(p.dirname(file));
    while (!folder.existsSync() && folder.parent.path != folder.path) {
      folder = folder.parent;
    }
    return folder.path;
  }
}
