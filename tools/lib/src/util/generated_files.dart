/// Whether [path] is build_runner output (freezed / json_serializable /
/// theme_extensions / auto_route / flutter_gen). The one place the
/// generated-file suffixes are listed — sweeps, deletions and part-checks all
/// defer to it.
///
/// A path fact rather than a workspace one, so the source index below the
/// workspace asks it without reaching up.
///
/// `.gen.dart` is flutter_gen's `assets.gen.dart`, and it was missing: a
/// `rename theme` rewrote the generated asset table as though it were
/// somebody's source, and the next build put it back.
bool isGenerated(String path) => generatedSuffixes.any(path.endsWith);

/// The suffixes [isGenerated] matches, as data — so the editor, which skips
/// build_runner output when deciding what to refresh on, reads this list
/// through the generated contract instead of keeping a shorter one.
const generatedSuffixes = [
  '.freezed.dart',
  '.g.dart',
  '.g.theme.dart',
  '.gr.dart',
  '.gen.dart',
];
