import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/util/version.dart';
import 'package:tools/src/version_files.dart';

import 'support/paths.dart';

/// `frx --version` says what was installed.
///
/// The constant and `pubspec.yaml` are two statements of one fact, and the
/// constant's own doc has said "keep in sync with `version:`" since it was
/// written — with nothing checking. That is the shape this repository has paid
/// for repeatedly: a rule stated in prose beside the thing it governs.
///
/// It matters more here than it looks. `dart install` takes the version from
/// the pubspec; `--version` prints the constant. When they part, the binary on
/// PATH reports a version it is not, and the only symptom is that a fix you
/// know you made is not in the tool you are running — which reads as the fix
/// being wrong.
///
/// A constant and not a read of the pubspec at runtime, because after
/// `dart install` the pubspec no longer sits beside the executable.
void main() {
  test('the version constant matches the pubspec', () {
    final declared = pubspecVersion.readFrom(
      File(p.join(toolsRoot, pubspecVersion.path)).readAsStringSync(),
    );

    expect(declared, isNotNull, reason: 'no `version:` in tools/pubspec.yaml');
    expect(
      frxVersion,
      declared,
      reason:
          'frxVersion and pubspec.yaml disagree, so `frx --version` reports '
          'something the installed binary is not. Change both, in '
          'lib/src/util/version.dart and pubspec.yaml.',
    );
  });

  test('the extension declares the same version', () {
    // A third statement of the same fact, and the one that reaches users who
    // never see this repository. The release ships both halves under one tag,
    // and the editor reads the CLI's contract out of generated constants — the
    // `--kind` sets, the doctor remedy ids — so a marketplace build paired with
    // an older binary offers kinds that binary rejects. The release workflow
    // refuses a tag the three disagree with; this catches the drift at the
    // commit that introduces it, which is where it is cheap to fix.
    final declared = extensionVersion.readFrom(
      File(p.join(toolsRoot, extensionVersion.path)).readAsStringSync(),
    );

    expect(
      declared,
      isNotNull,
      reason: 'no `"version"` in vscode/package.json',
    );
    expect(
      declared,
      frxVersion,
      reason:
          'the extension and the CLI ship on one tag, and their versions have '
          'parted. Change all three: tools/pubspec.yaml, '
          'tools/lib/src/util/version.dart and tools/vscode/package.json.',
    );
  });

  group('the line tells two builds of one version apart', () {
    test('a stamped build names its commit and that commit date', () {
      expect(
        versionLine(commit: '678d5db', date: '2026-09-27'),
        'frx $frxVersion (678d5db, 2026-09-27)',
      );
    });

    test('an unstamped one says so, not the bare number of a release', () {
      expect(versionLine(), 'frx $frxVersion (unstamped build)');
    });

    test('the front of it is still what the extension reads', () {
      // `/^frx\s+(\S+)/` in vscode/src/resolve.ts: the version and nothing of the
      // stamp, which would otherwise be compared as part of a semver.
      final read = RegExp(r'^frx\s+(\S+)').firstMatch(versionLine());
      expect(read?.group(1), frxVersion);
    });
  });

  test('the version is a version', () {
    // Cheap, and it catches the paste that drops a digit or leaves a `^`.
    expect(
      versionShape.hasMatch(frxVersion),
      isTrue,
      reason: '"$frxVersion" is not a version all three files can hold',
    );
  });
}
