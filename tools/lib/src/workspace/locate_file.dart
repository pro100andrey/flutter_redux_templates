import 'dart:io';

import 'package:path/path.dart' as p;

import 'frx_workspace.dart';

/// The file at [relativePath] under the project root found from [startDir]
/// (or the current directory) — see [walkUpForMarker] for how the root is
/// found. For a caller with no workspace yet; one that holds a workspace joins
/// onto its root instead.
File locateFile(String relativePath, {String? startDir}) {
  final root = walkUpForMarker(
    startDir,
    relativePath,
    (origin) =>
        'Could not find "$relativePath" walking up from "$origin". '
        'Run this from inside the monorepo, or pass --root.',
  );
  // Normalised: `p.join` keeps the `/` inside [relativePath] as it is, so on
  // Windows this was `C:\…\business/lib/redux\app_state.dart`, and every path
  // derived from it — the redux dir, each substate's files — reached graph
  // JSON and findings with both separators in it.
  return File(p.normalize(p.join(root.path, relativePath)));
}
