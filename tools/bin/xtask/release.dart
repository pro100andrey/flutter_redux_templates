/// The CLI's own verbs: the binary, the version, the packed template.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:tools/src/version_files.dart';
import 'package:xtask/xtask.dart';

import 'support.dart';

/// After `dart install .`: which frx answers on PATH, or that none does.
Future<int> cliVerify(VerbContext context) async {
  final version = await outputOf(context, ['frx', '--version']);
  if (version != null) {
    context.log('✓ ${version.trim()} on PATH');
  } else {
    context.log(
      '⚠ installed, but frx is not on PATH — add '
      '~/Library/Application Support/Dart/install/bin (macOS) or '
      '~/.dart/install/bin',
    );
  }
  return ExitCode.success;
}

/// The commit the checkout is at and that commit's date, or null outside git.
///
/// The commit's date and not the clock's: five runners build one release, and
/// their binaries should say the same thing about it. `+changes` marks a
/// binary holding source no commit has; asked of what is compiled in, so a
/// lock file `pub get` rewrote on the runner does not mark a release.
///
/// `safe.directory` is named because the Linux release builds in a container
/// whose user does not own the checkout, and git refuses to read it there.
Future<({String commit, String date})?> buildStamp(
  VerbContext context,
) async {
  final git = ['git', '-c', 'safe.directory=${context.root}'];
  final head = await outputOf(context, [
    ...git,
    'log',
    '-1',
    '--abbrev=7',
    '--format=%h %cs',
  ]);
  final changed = await outputOf(context, [
    ...git,
    'status',
    '--porcelain',
    '--',
    'tools/bin',
    'tools/lib',
  ]);
  if (head == null || changed == null) {
    return null;
  }
  final [commit, date] = head.trim().split(' ');
  return (
    commit: changed.trim().isEmpty ? commit : '$commit+changes',
    date: date,
  );
}

/// `dart compile exe` builds for the host and does not cross-compile. Worth
/// having locally to check what an install actually gets: `dart install` and
/// `dart run` both take different paths through the SDK than an AOT snapshot
/// does — and it is the binary a release attaches, built on each platform's
/// own runner.
///
/// The CLI is self-contained: the template `frx create` unpacks is a
/// generated Dart source, and the skills and contract it writes are string
/// constants, so the binary needs no files beside it. Three things are then
/// asked of it, each a different way an AOT build can be broken while still
/// linking: it runs at all, it parses a real project (the analyzer front end
/// works), and `create --dry-run` decodes the embedded template archive — the
/// one artifact that is a data blob rather than code, and so the one a compile
/// could plausibly mangle. All three cost about a second and need no network.
Future<int> dist(VerbContext context) async {
  final tools = p.join(context.root, 'tools');
  Directory(p.join(tools, 'dist')).createSync(recursive: true);
  final out = p.join('dist', Platform.isWindows ? 'frx.exe' : 'frx');
  final stamp = await buildStamp(context);
  if (stamp == null) {
    context.log(
      'git names no commit for $tools, so the binary could not say which one '
      'it is — build it from a checkout',
    );
    return ExitCode.taskFailed;
  }
  final compiled = await context.run([
    'dart',
    'compile',
    'exe',
    '--define=FRX_COMMIT=${stamp.commit}',
    '--define=FRX_COMMIT_DATE=${stamp.date}',
    'bin/frx.dart',
    '-o',
    out,
  ]);
  if (compiled != ExitCode.success) {
    return compiled;
  }
  final frx = p.join(tools, out);
  // Read back, not trusted: a definition the compiler drops leaves a binary
  // that runs perfectly and cannot be told from the last one.
  final said = (await outputOf(context, [frx, '--version']))?.trim();
  if (said == null || !said.contains(stamp.commit)) {
    context.log('built from ${stamp.commit}, but --version says "$said"');
    return ExitCode.taskFailed;
  }
  final smoke = Directory.systemTemp.createTempSync('frx_smoke_');
  try {
    for (final args in [
      ['--version'],
      ['list-substates', '--root', '..'],
      ['create', 'smoke_app', '--dry-run', '--target', smoke.path],
    ]) {
      final ran = await context.run([frx, ...args]);
      if (ran != ExitCode.success) {
        return ran;
      }
    }
  } finally {
    smoke.deleteSync(recursive: true);
  }
  context.log('${sizeOf(File(frx))}  $out');
  return ExitCode.success;
}

/// One version, and six files that carry it: the three declarations
/// (pubspec.yaml, version.dart, package.json with its lock), the CHANGELOG
/// heading the Marketplace shows, and the `.frx-owned` stamp `update-skills`
/// writes from the running CLI. The release refuses a tag the declarations
/// disagree with, but nothing failed on the stamp: v0.3.0 and v0.3.1 both
/// shipped the version before. So this does all six, the stamp last — it
/// derives from the constant. The template needs no repack: the skills are
/// not packed, `frx create` writes them.
///
/// Everything that can refuse is asked before anything is written: the
/// version's shape (no `+build`, which npm strips, so the three could never
/// agree), both declarations, the CHANGELOG heading. What is left can fail
/// only on a tool, and says which step to rerun.
Future<int> version(VerbContext context) async {
  if (context.args.length != 1) {
    context.log('usage: dart run :xtask version -- 1.2.3');
    return ExitCode.invalidFile;
  }
  final v = context.args.single;
  if (!versionShape.hasMatch(v)) {
    context.log(
      '"$v" is not a version npm keeps as written — '
      'MAJOR.MINOR.PATCH, optionally -prerelease, no +build',
    );
    return ExitCode.invalidFile;
  }
  final tools = p.join(context.root, 'tools');
  final edits = <(File, String)>[];
  for (final declaration in [pubspecVersion, constantVersion]) {
    final file = File(p.join(tools, declaration.path));
    final after = declaration.writeTo(file.readAsStringSync(), v);
    if (after == null) {
      context.log('${file.path}: declares no version to replace');
      return ExitCode.taskFailed;
    }
    edits.add((file, after));
  }

  // The notes accumulate under `## Unreleased`; the bump names them. A
  // rerun finds them named already. Neither is a release with no notes.
  final changelog = File(p.join(tools, 'vscode', 'CHANGELOG.md'));
  final notes = changelog.readAsStringSync();
  final unreleased = RegExp(r'^## Unreleased$', multiLine: true);
  if (unreleased.hasMatch(notes)) {
    edits.add((changelog, notes.replaceFirst(unreleased, '## $v')));
  } else if (!notes.contains(
    RegExp('^## ${RegExp.escape(v)}\$', multiLine: true),
  )) {
    context.log(
      '${changelog.path}: no `## Unreleased` to name $v, '
      'and no `## $v` already — the release would have no notes',
    );
    return ExitCode.taskFailed;
  }

  final bumped = await context.run([
    'npm',
    'version',
    v,
    '--no-git-tag-version',
    '--allow-same-version',
  ], workingDirectory: 'tools/vscode');
  if (bumped != ExitCode.success) {
    return bumped;
  }
  for (final (file, content) in edits) {
    file.writeAsStringSync(content);
  }

  final verified = await context.run([
    'dart',
    'test',
    'test/version_test.dart',
  ], workingDirectory: 'tools');
  if (verified != ExitCode.success) {
    context.log(
      'the three files disagree — see `dart test test/version_test.dart`',
    );
    return ExitCode.taskFailed;
  }

  // `dart run` compiles version.dart as just written, so the stamp is $v.
  final stamped = await context.run([
    'dart',
    'run',
    ':xtask',
    'skills',
  ], workingDirectory: 'tools');
  if (stamped != ExitCode.success) {
    context.log(
      'the .frx-owned stamp is still the old version — '
      'rerun `cd tools && dart run :xtask skills`',
    );
    return stamped;
  }

  context
    ..log('✓ $v in all six: the declarations, the CHANGELOG, the stamp')
    ..log('')
    ..log("  git commit -am 'v$v' && git push origin main")
    ..log('  # once CI on that commit is green:')
    ..log('  git tag v$v && git push origin v$v');
  return ExitCode.success;
}

/// The archive `frx create` unpacks — a derived artifact like docs/flows, and
/// it goes stale the moment the product moves. `cli-test` catches that:
/// template_freshness_test.dart is part of it.
///
/// None of the three flags is adjustable. `-f base64` keeps the payload a
/// single string literal; `-f bytes` writes the same archive as a const list
/// 4.7× the size. `-n frx` names the constant `create_command.dart` imports.
/// The manifest is not passed because `pack` reads ../mold.yaml, beside the
/// project it packs.
Future<int> packTemplate(VerbContext context) async {
  const out = 'lib/src/template/template.g.dart';
  final packed = await context.run([
    'dart',
    'run',
    'mold:mold',
    'pack',
    '..',
    '-f',
    'base64',
    '-n',
    'frx',
    '-o',
    out,
  ]);
  if (packed != ExitCode.success) {
    return packed;
  }
  context.log(
    '✓ ${sizeOf(File(p.join(context.workingDirectory, out)))} embedded — run '
    "'dart test test/template_freshness_test.dart' to confirm",
  );
  return ExitCode.success;
}
