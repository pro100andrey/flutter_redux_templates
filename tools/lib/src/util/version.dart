/// The frx CLI version.
///
/// Pinned to `version:` in `pubspec.yaml` by `version_test.dart` — the doc
/// used to say "keep in sync" and nothing checked. Kept as a compile-time
/// constant (not read from pubspec at runtime) so `frx --version` works after
/// `dart install`, where the pubspec no longer sits next to the executable.
const frxVersion = '0.5.1';

/// The commit a compiled binary was built from, and that commit's date.
///
/// Handed to `dart compile exe` by the `dist` task, which is what a release
/// builds with. Empty under `dart run` and `dart install`, neither of which
/// takes a definition.
///
/// The version alone cannot tell two builds apart: it moves once a release,
/// and a hundred commits between two of them all called themselves 0.3.7.
// A build stamp is what an environment declaration is for: known only to
// whoever compiles, and constant ever after.
// ignore: do_not_use_environment
const _commit = String.fromEnvironment('FRX_COMMIT');
// As above.
// ignore: do_not_use_environment
const _commitDate = String.fromEnvironment('FRX_COMMIT_DATE');

/// What `frx --version` prints: `frx 0.4.0 (678d5db, 2026-09-27)`.
///
/// `frx <version>` first and unchanged, because the VS Code extension reads the
/// version off the front of the line. A build nobody stamped says so, rather
/// than looking like the release it shares a number with.
String versionLine({String commit = _commit, String date = _commitDate}) {
  final build = commit.isEmpty
      ? 'unstamped build'
      : [commit, if (date.isNotEmpty) date].join(', ');
  return 'frx $frxVersion ($build)';
}
