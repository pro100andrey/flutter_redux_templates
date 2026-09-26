import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The directories of `lib/src`, lowest first. A file may import a file in its
/// own directory or in a directory of a lower layer — never one beside it, and
/// never one above.
///
/// - `util` holds what knows nothing of frx's architecture: casing, the
///   console, the refusal every tier raises, the version constant, which paths
///   are build_runner output.
/// - `config` reads `.frxrc`, which the workspace and the runner both consult.
/// - `ast` parses and splices Dart source — the index, the edit primitives, a
///   directive's URI resolved to a file — without knowing which project it is
///   reading.
/// - `workspace` is the project: its root, its packages, which package a file
///   is in, and which package supplies a type.
/// - `model` is the naming conventions, forwards and backwards, and where a
///   declaration belongs.
/// - `redux` and `routing` read and edit the wiring files; `engine` applies a
///   changeset. None of the three needs another.
/// - `scaffold` renders new artifacts and writes packages through the engine;
///   `flow` reads behaviour out of the wiring the two tiers below it read.
/// - `graph` joins every reader, the flow ones included.
/// - `skills`, `upgrade` and `template` are what the CLI ships besides wiring:
///   its agent skills, its own self-update, its packed project template.
/// - `audit` reports on all of the above, including whether the skills are
///   current and whether a stamp is older than this frx.
/// - `commands` are the verbs; the runner in `lib/src` itself registers them.
/// - `contract` derives the editor's constants from the runner, so it sits
///   above it; only `bin/` and the tests read it.
///
/// A directory not listed fails the test, so a new one is placed on purpose
/// rather than wherever its first import happens to point.
const _layers = <List<String>>[
  ['util'],
  ['config'],
  ['ast'],
  ['workspace'],
  ['model'],
  ['redux', 'routing', 'engine'],
  ['scaffold', 'flow'],
  ['graph'],
  ['skills', 'upgrade', 'template'],
  ['audit'],
  ['commands'],
  [_root],
  ['contract'],
];

/// The files directly in `lib/src` — the runner and the version declarations.
const _root = '(lib/src)';

/// File-level imports that break the order, each with why it is tolerated.
///
/// Pinned to the file pair rather than the directory pair, so the exception
/// admits this one import and not a second one from the same directory.
const _exceptions = <String, String>{
  'engine/build_step.dart -> flow/flow_docs.dart':
      '`settle` refreshes docs/flows after every applied changeset, through '
      "build_step's `refreshFlowDocs`. Handing that refresh in from the "
      'caller removes this import, and this entry with it.',
};

void main() {
  final src = p.join(Directory.current.absolute.path, 'lib', 'src');
  final rank = {
    for (final (i, layer) in _layers.indexed)
      for (final dir in layer) dir: i,
  };

  String dirOf(String path) {
    final parts = p.split(p.relative(path, from: src));
    return parts.length == 1 ? _root : parts.first;
  }

  final dartFiles = Directory(src)
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .toList();

  // Every import, export and part URI that names a file under lib/src, as
  // (importer, imported) — read off the parse tree, so a directive spelled
  // inside a template string is not mistaken for one.
  final edges = <(String, String)>[
    for (final file in dartFiles)
      for (final directive in parseString(
        content: file.readAsStringSync(),
        path: file.path,
        throwIfDiagnostics: false,
      ).unit.directives.whereType<UriBasedDirective>())
        if (_target(directive.uri.stringValue, file.path, src)
            case final target?)
          (file.path, target),
  ];

  test('every directory of lib/src has a layer', () {
    final dirs = {for (final f in dartFiles) dirOf(f.path)};
    expect(
      dirs.difference(rank.keys.toSet()),
      isEmpty,
      reason: 'Place the new directory in `_layers`.',
    );
  });

  test('every import points to a lower layer', () {
    final violations = <String>[];
    for (final (from, to) in edges) {
      final a = dirOf(from);
      final b = dirOf(to);
      if (a == b || rank[a] == null || rank[b] == null) {
        continue;
      }
      if (rank[a]! <= rank[b]!) {
        final pair = '${_rel(from, src)} -> ${_rel(to, src)}';
        if (!_exceptions.containsKey(pair)) {
          violations.add('$pair  ($a may not import $b)');
        }
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('every exception is still needed', () {
    final present = {
      for (final (from, to) in edges) '${_rel(from, src)} -> ${_rel(to, src)}',
    };
    expect(
      _exceptions.keys.where((e) => !present.contains(e)),
      isEmpty,
      reason: 'The import is gone; remove its entry from `_exceptions`.',
    );
  });
}

/// The file under [src] that [uri], written in [from], names — or null for a
/// `dart:` or third-party URI, or one that names nothing there.
String? _target(String? uri, String from, String src) {
  if (uri == null) {
    return null;
  }
  final String path;
  if (uri.startsWith('package:tools/')) {
    path = p.join(p.dirname(src), uri.substring('package:tools/'.length));
  } else if (uri.contains(':')) {
    return null;
  } else {
    path = p.join(p.dirname(from), uri);
  }
  final normal = p.normalize(path);
  return p.isWithin(src, normal) && File(normal).existsSync() ? normal : null;
}

/// [path] relative to [src], `/`-separated, as `_exceptions` spells it.
String _rel(String path, String src) =>
    p.split(p.relative(path, from: src)).join('/');
