import 'dart:io';

import 'package:tools/src/ast/library_resolver.dart';

import 'paths.dart';

/// Reads a resolved dependency's source off disk, so a test can check frx's
/// transcription of a package against the package.
///
/// `tools/pubspec.yaml` depends on `analyzer`, `args`, `path` and a handful of
/// tooling packages — and deliberately on none of the app's, so its heavy
/// analyzer dependency stays out of the app's resolution. The consequence is
/// that **every fact frx knows about async_redux, auto_route or freezed is a
/// transcription**, and a test that asserts one against frx's own enum is
/// testing the transcription against itself. That is how the mixin catalogue
/// drifted five behind the package while the test named "guards against the
/// list drifting behind the package again" stayed green.
///
/// The library cannot import those packages. A test can read them.

/// The `lib/` of [package] as resolved for the monorepo, or null when it is
/// not resolved here.
///
/// Null is the normal answer in a checkout where `flutter pub get` has not
/// run, and in a standalone `dart install --source path tools`. Callers skip
/// rather than fail — a test that cannot see the package has learned nothing,
/// which is different from having learned that frx is wrong.
///
/// Read from [repoRoot], not from the cwd: this monorepo resolves `tools`
/// under `tools/.dart_tool/` and the Flutter packages at the repo root, and
/// only the latter has ever heard of async_redux. The resolver reads the
/// nearest config, so starting in `tools/` would always answer "not
/// resolved".
Directory? packageLibOf(String package) {
  final lib = LibraryResolver(repoRoot).packageLib(package);
  if (lib == null) {
    return null;
  }
  final dir = Directory(lib);
  return dir.existsSync() ? dir : null;
}

/// Every `.dart` file under [dir], recursively.
Iterable<File> packageDartFiles(Directory dir) => dir
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'));
