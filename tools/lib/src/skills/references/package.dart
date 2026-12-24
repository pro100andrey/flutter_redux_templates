import '../../scaffold/package_kind.dart';

/// The optional packages, and what adding one writes.
final packageReference =
    '''
# A package: `frx add-package`

Each package below is optional, and a project may have been created without it
— `frx create --without <kind>,…` is what leaves one out. `app`, `business`,
`ui` and `localization` are not — the app does not compile without them, so
there is nothing to add.

${_packageTable()}

## What it writes

Five files and two kinds of edit, applied together or not at all: the package's
`pubspec.yaml` (with `resolution: workspace`, the line that makes it a member),
`analysis_options.yaml`, `build.yaml` where a builder runs, `.gitignore`,
`lib/.gitkeep` — one entry spliced into the root pubspec's `workspace:` list,
and the path dependency spliced into each package that declares it
(${_declarers()}). This skill's table gains the rows of the commands that write
into it.

A **different** package that wants to import `package:models/…` still needs the
entry in its own `pubspec.yaml`. Asking for a package that is already a member
writes nothing and says so.

## After it runs

**`flutter pub get` from the workspace root, before anything else.** A new
member changes what pub resolves, and until it has run the package is a
directory the analyzer cannot see. That is why this command runs no codegen of
its own — build_runner needs the resolution it just invalidated.
''';

/// One row per package `add-package` can create, read off the catalogue it
/// creates from: a table typed out beside an enum is one that drifts a kind at
/// a time.
String _packageTable() => [
  '| kind | holds | written into by |',
  '| --- | --- | --- |',
  for (final kind in PackageKind.values) _packageRow(kind),
].join('\n');

String _packageRow(PackageKind kind) {
  final writers = kind.writtenBy.isEmpty
      ? 'nothing'
      : kind.writtenBy.map((w) => '`$w`').join(', ');
  return '| `${kind.dir}` | ${kind.summary} | $writers |';
}

/// Which packages declare each one — [PackageKind.dependents], in words.
String _declarers() => [
  for (final kind in PackageKind.values)
    '`${kind.dir}` in ${_quoted(kind.dependents).join(' and ')}',
].join('; ');

Iterable<String> _quoted(Set<String> names) =>
    (names.toList()..sort()).map((n) => '`$n`');
