import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// A scratch directory for a test that lays down its own files.
///
/// What forty `createTempSync` calls and a dozen local `put` closures spelled
/// out by hand: the directory, a way to write a file at a relative path with
/// the folders above it, and the deletion. The deletion is registered here,
/// with `addTearDown`, so it cannot be forgotten and a failed expectation
/// still cleans up — which also means a tree can only be made inside a test,
/// a `setUp` or a `setUpAll`, and lives exactly as long as that scope.
class TempTree {
  TempTree([String prefix = 'frx_tree_'])
    : root = Directory.systemTemp.createTempSync(prefix) {
    addTearDown(dispose);
  }

  final Directory root;

  /// Normalised, so a [relative] written with `/` compares equal to what the
  /// CLI reports on Windows, where `p.join` keeps the `/` and the CLI does not.
  String path(String relative) => p.normalize(p.join(root.path, relative));

  File file(String relative) => File(path(relative));

  Directory dir(String relative) => Directory(path(relative));

  String read(String relative) => file(relative).readAsStringSync();

  /// Writes [content] at [relative], creating the folders above it.
  File put(String relative, String content) => file(relative)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);

  /// Deletes the tree now rather than at teardown. Safe to call twice.
  void dispose() {
    if (root.existsSync()) {
      root.deleteSync(recursive: true);
    }
  }
}
