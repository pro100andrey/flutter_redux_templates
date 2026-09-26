import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:mold/mold.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../engine/changeset.dart';
import '../engine/write_path.dart';
import '../scaffold/package_scaffold.dart';
import '../skills/skill_gen.dart';
import '../template/template.g.dart';
import '../util/console.dart';
import '../util/dart_names.dart';
import '../util/exit_codes.dart';
import 'frx_command.dart';
import 'options.dart';

/// Materialises this monorepo under a new name.
///
/// **The template is this repository**, packed by `mold` and embedded as base64
/// in `lib/src/template/template.g.dart`, so `frx create` needs neither a
/// checkout nor a network — install frx once and scaffold anywhere. What gets
/// renamed is declared in the repo's `mold.yaml`, which travels inside the
/// archive; nothing about the renaming lives here.
///
/// **The template has no placeholders in its source**, which is the whole
/// point: it builds, runs and has tests, so it stays current by being the thing
/// we actually use. Its identity token is `flutter_application_1` — exactly
/// what `flutter create flutter_application_1` emits, so the platform folders
/// can be regenerated at any Flutter upgrade and diffed against ours.
///
/// **`--without` is what makes the optional packages optional.** `add-package`
/// exists to put `models`, `http_client` or `storage` back into a project that
/// does not have them, and until now nothing could produce such a project: the
/// archive is the whole repository, and every member came with it. What may be
/// dropped is not a list kept here — it is read off the archive, as "no Dart
/// file outside the package imports it", so `storage` is refused by the same
/// rule that would start refusing `http_client` the day something wires it up.
///
/// **It deliberately does not emit the changeset format** the other writing
/// commands share. That format carries a unified diff per change so a reviewer
/// can see an edit that has not happened yet; here every one of five
/// hundred–odd files is a creation into an empty directory, so the diffs would
/// be the files themselves and the plan would be larger than the archive.
/// Counts and the resolved identity are what a caller can act on.
class CreateCommand extends Command<int> {
  CreateCommand() {
    argParser
      ..addOption(
        'target',
        abbr: 't',
        help: 'Directory to create. Defaults to ./<project_name>.',
      )
      ..addOption(
        'org',
        help:
            'Reverse-DNS organisation prefix — the stem of the Android '
            'applicationId, the Apple bundle identifier and the Kotlin '
            'package.',
        defaultsTo: 'com.example',
      )
      ..addOption(
        'title',
        help:
            'The name shown to the user, on the device and in the app itself. '
            'Defaults to <project_name> in Title Case.',
      )
      ..addMultiOption(
        'without',
        allowed: [for (final k in PackageKind.values) k.dir],
        help:
            'Leave an optional package out of the new project. Repeatable, or '
            'comma-separated. `frx add-package <kind>` puts one back.',
        valueHelp: 'package',
      )
      ..addFlag(
        'dry-run',
        negatable: false,
        help: 'List what would be written, without writing it.',
      )
      ..addFlag('json', negatable: false, help: kMachineHelp);
  }

  @override
  String get name => 'create';

  @override
  String get description => 'Create a new project from this monorepo template.';

  @override
  String get invocation => 'frx create <project_name> [options]';

  /// A Dart package name — and the stem every platform identifier derives from.
  static final _projectName = RegExp(r'^[a-z][a-z0-9_]*$');

  /// One segment of `--org`. Narrower than either platform alone, because
  /// every segment lands in both: the Android application id and the Kotlin
  /// package refuse `-`, and an Apple bundle identifier refuses `_`.
  static final _orgSegment = RegExp(r'^[A-Za-z][A-Za-z0-9]*$');

  /// Why [name] would break the project it names, or null when it would not.
  ///
  /// The shape check above is pub's; these are the ones it cannot make, each
  /// of which `create` used to accept and hand to `flutter pub get` or a
  /// platform build to reject:
  ///
  /// * the name of a **package the template carries** — the root pubspec is a
  ///   workspace whose members are `business`, `app`, `ui` …, and "Workspace
  ///   members must have unique names";
  /// * the name of a **dependency** they declare (`flutter`, `async_redux`) —
  ///   a package cannot depend on itself;
  /// * a **keyword** — the name is the last segment of the Android
  ///   application id and the Kotlin/Java package, so `class` wrote
  ///   `com.example.class`, which no Android build accepts.
  ///
  /// Read off the template's own pubspecs rather than listed, so a package
  /// the template gains is refused the day it ships.
  static String? _nameProblem(String name, Map<String, List<int>> template) {
    if (DartNames.problem(name) case final problem?) {
      return problem;
    }
    if (_platformKeyword(name) case final language?) {
      return '"$name" is a $language keyword, and the Android application id '
          'ends in it';
    }

    // Package names first: `business` is both a member and a dependency of
    // `app`, and the member is the answer that says what is wrong.
    final members = <String, String>{};
    final dependencies = <String, String>{};
    for (final MapEntry(key: path, value: content) in template.entries) {
      if (p.posix.basename(path) != 'pubspec.yaml') {
        continue;
      }
      final Object? doc;
      try {
        doc = loadYaml(utf8.decode(content));
      } on Object {
        continue; // a templated pubspec that is not YAML until rendered
      }
      if (doc is! YamlMap) {
        continue;
      }

      if (doc['name'] case final String member) {
        members[member] = p.posix.dirname(path);
      }
      for (final section in const [
        'dependencies',
        'dev_dependencies',
        'dependency_overrides',
      ]) {
        if (doc[section] case final YamlMap deps) {
          for (final dep in deps.keys.whereType<String>()) {
            dependencies[dep] ??= path;
          }
        }
      }
    }

    if (members[name] case final dir?) {
      return 'the template already has a package called "$name" ($dir/), and '
          'workspace members need unique names';
    }
    if (dependencies[name] case final pubspec?) {
      return 'the template depends on a package called "$name" ($pubspec), '
          'and a package cannot depend on itself';
    }
    return null;
  }

  /// Why [org] would break the identifiers it prefixes, or null when it would
  /// not.
  ///
  /// Each segment is held to what the name is held to as the last one — they
  /// are segments of the same Android application id and Kotlin package — and
  /// to the Apple bundle identifier besides. Dart's own words are not asked
  /// about: the org is never written into Dart.
  static String? _orgProblem(String org) {
    for (final segment in org.split('.')) {
      if (segment.isEmpty) {
        return 'it has an empty segment';
      }
      if (!_orgSegment.hasMatch(segment)) {
        return '"$segment" must be letters and digits, starting with a letter '
            '— Android refuses "-" and Apple refuses "_"';
      }
      if (_platformKeyword(segment) case final language?) {
        return '"$segment" is a $language keyword';
      }
    }
    return null;
  }

  /// The language that reserves [word] as a package segment, or null.
  static String? _platformKeyword(String word) => _javaKeywords.contains(word)
      ? 'Java'
      : _kotlinKeywords.contains(word)
      ? 'Kotlin'
      : null;

  /// Java's reserved words and literals — no Android package segment may be
  /// one.
  static const _javaKeywords = {
    'abstract',
    'assert',
    'boolean',
    'break',
    'byte',
    'case',
    'catch',
    'char',
    'class',
    'const',
    'continue',
    'default',
    'do',
    'double',
    'else',
    'enum',
    'extends',
    'false',
    'final',
    'finally',
    'float',
    'for',
    'goto',
    'if',
    'implements',
    'import',
    'instanceof',
    'int',
    'interface',
    'long',
    'native',
    'new',
    'null',
    'package',
    'private',
    'protected',
    'public',
    'return',
    'short',
    'static',
    'strictfp',
    'super',
    'switch',
    'synchronized',
    'this',
    'throw',
    'throws',
    'transient',
    'true',
    'try',
    'void',
    'volatile',
    'while',
  };

  /// Kotlin's hard keywords. `MainActivity.kt` declares its package plainly,
  /// and a plain `package` declaration cannot name one.
  static const _kotlinKeywords = {
    'as',
    'break',
    'class',
    'continue',
    'do',
    'else',
    'false',
    'for',
    'fun',
    'if',
    'in',
    'interface',
    'is',
    'null',
    'object',
    'package',
    'return',
    'super',
    'this',
    'throw',
    'true',
    'try',
    'typealias',
    'typeof',
    'val',
    'var',
    'when',
    'while',
  };

  /// The new project's identity — the variables `mold.yaml` substitutes —
  /// from [results], refused as a usage error when the name or the org would
  /// break a package or a platform identifier. [template] is the archive's
  /// files, whose pubspecs say which names are taken.
  Map<String, String> _identity(
    ArgResults results,
    Map<String, List<int>> template,
  ) {
    if (results.rest.length != 1) {
      usageException('Expected exactly one <project_name> argument.');
    }
    final name = results.rest.single;
    if (!_projectName.hasMatch(name)) {
      usageException(
        '"$name" is not a usable project name. Use lower_snake_case starting '
        'with a letter: it becomes the Dart package name, and every platform '
        'identifier is derived from it.',
      );
    }
    if (_nameProblem(name, template) case final problem?) {
      usageException('"$name" cannot name a project: $problem.');
    }

    final org = results.option('org')!;
    if (_orgProblem(org) case final problem?) {
      usageException(
        '--org "$org" cannot prefix the app identifiers: $problem. Each '
        'segment starts the Android application id, the Kotlin package and '
        'the Apple bundle identifier.',
      );
    }

    return {
      'project_name': name,
      'org': org,
      // A display name is not a mechanical function of a package name —
      // `acme_crm` should read "Acme CRM", which no transform can know. Title
      // Case is a decent guess, and `--title` is how you disagree with it.
      'app_title': results.option('title') ?? _titleCase(name),
    };
  }

  @override
  Future<int> run() async {
    final results = argResults!;
    // Decoded and read once, and handed to every reader below: it is half a
    // megabyte of base64, and unpacking it is not free either.
    final bytes = base64Decode(kFrxTemplateBase64);
    final files = const ArchiveReader().read(bytes).files;

    final vars = _identity(results, files);
    final target = p.absolute(
      results.option('target') ?? vars['project_name']!,
    );

    final asJson = results.flag('json');
    final applying = !results.flag('dry-run');
    final warnings = <String>[];
    // `allowed:` on the option has already refused anything not in the
    // catalogue, so every name here resolves.
    final without = [
      for (final name in results.multiOption('without'))
        PackageKind.byName(name)!,
    ];

    final skills = SkillGen(runner!.visibleCommands).files();

    try {
      // Planned in both cases, and then applied. The plan is the unpack minus
      // the writes, so running it first costs one in-memory substitution pass
      // and buys the same honest counts on both paths — a report that only knew
      // how to describe a rehearsal would have to guess at the real thing.
      final plan = const Unbundler().plan(
        bytes: bytes,
        targetDir: target,
        vars: vars,
        onWarning: warnings.add,
      );

      final reached = packageImportersOf(files, without);
      if (reached.isNotEmpty) {
        _refuse(reached, target: target, asJson: asJson);
        return exitFailure;
      }

      if (applying) {
        await const Unbundler().unbundleBytes(
          source: bytes,
          targetDir: target,
          vars: vars,
        );
        if (!await _prune(without, target: target)) {
          return exitFailure;
        }
        _writeSkills(skills, target: target);
      }

      for (final warning in warnings) {
        console.err.writeln('⚠ $warning');
      }
      _report(
        UnpackPlan(_kept(plan, omitted: without)),
        skills: skills.length,
        target: target,
        vars: vars,
        applied: applying,
        omitted: without,
        asJson: asJson,
      );
      return 0;
    } on ValidationException catch (e) {
      // The destination is unusable, or a variable did not resolve. Nothing has
      // been written: mold validates before it writes.
      for (final error in e.errors) {
        console.err.writeln('✗ $error');
      }
      return exitFailure;
    }
  }

  /// Writes the agent skills this frx generates into the new project.
  ///
  /// Not in the archive — see `.claude/skills/**` in `mold.yaml` — so a
  /// project's skills describe the binary that made it, and a version bump no
  /// longer has to repack the template for its one-line stamp. No mold
  /// substitution to apply: the skills name commands and files, never the
  /// template's identity tokens.
  static void _writeSkills(
    Map<String, String> skills, {
    required String target,
  }) {
    for (final MapEntry(key: path, value: content) in skills.entries) {
      File(p.join(target, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);
    }
  }

  /// Removes [omitted] from the freshly unpacked tree at [target]. False when
  /// something went wrong, having said so and put the packages back.
  ///
  /// **Unpacked whole and then pruned**, rather than filtered on the way out:
  /// `Unbundler` takes no file filter, and re-implementing its write path to
  /// skip entries would fork the very computation `plan` exists to keep honest.
  ///
  /// One kind at a time, because two omissions can touch one pubspec and an
  /// `EditFile` carries the `before` it was planned against — a second edit
  /// planned against the same disk would overwrite the first. One transaction
  /// around the whole loop, so the outcome is a project with every package or a
  /// project with the ones asked for, and never a half-pruned tree.
  Future<bool> _prune(
    List<PackageKind> omitted, {
    required String target,
  }) async {
    if (omitted.isEmpty) {
      return true;
    }

    final transaction = WriteTransaction();
    try {
      await withTransaction(transaction, () async {
        for (final kind in omitted) {
          await apply(
            Changeset(omitPackage(target, kind)),
            format: false,
          );
        }
      });
    } on Object catch (error) {
      final restoreErrors = transaction.rollback();
      console.err
        ..writeln('✗ could not leave the packages out: $error')
        ..writeln(
          restoreErrors.isEmpty
              ? '  The project was created with every package — nothing was '
                    'pruned. Delete $target and start over; `create` refuses '
                    'a target that is not empty, so re-running it here will '
                    'not get past the directory that is now in the way.'
              : '  The rollback did not fully succeed:\n'
                    '${restoreErrors.map((e) => '    $e').join('\n')}',
        );
      return false;
    }
    // No `settle`: its two steps are `dart format` on what was written and the
    // `docs/flows` refresh, and this transaction only deletes and edits YAML.
    return true;
  }

  /// Says which omitted packages are imported, and by what.
  ///
  /// Structured when the caller asked for structure. Every success path of this
  /// command emits one JSON object, and the list of importing files is exactly
  /// what a caller would surface — a refusal that dropped to prose would be the
  /// one outcome `--json` could not read.
  void _refuse(
    Map<PackageKind, List<String>> reached, {
    required String target,
    required bool asJson,
  }) {
    if (asJson) {
      console.out.writeln(
        jsonEncode({
          'command': name,
          'applied': false,
          'target': target,
          'error': 'imported',
          'imported': {
            for (final entry in reached.entries) entry.key.dir: entry.value,
          },
        }),
      );
      return;
    }

    for (final entry in reached.entries) {
      console.err.writeln(
        '✗ "${entry.key.dir}" cannot be left out — '
        '${entry.value.length} file(s) import it:',
      );
      for (final file in entry.value.take(5)) {
        console.err.writeln('    $file');
      }
      if (entry.value.length > 5) {
        console.err.writeln('    … and ${entry.value.length - 5} more');
      }
    }
  }

  /// The planned files that survive [omitted] — what the report has to count,
  /// since the ones under an omitted package are not going to be there.
  ///
  /// A [PlannedFile]'s `to` is its path *inside the archive* after renaming,
  /// not its destination on disk, so the package directory it is tested against
  /// is the bare `models`, not `<target>/models`. Joining the target here made
  /// every path resolve against the current directory instead, and a package's
  /// own files stopped counting as its own.
  static List<PlannedFile> _kept(
    UnpackPlan plan, {
    required List<PackageKind> omitted,
  }) {
    if (omitted.isEmpty) {
      return plan.files;
    }
    return [
      for (final file in plan.files)
        if (!omitted.any((kind) => isUnderPackageDir(kind.dir, file.to))) file,
    ];
  }

  /// Say what was (or would be) created.
  void _report(
    UnpackPlan plan, {
    required int skills,
    required String target,
    required Map<String, String> vars,
    required bool applied,
    required List<PackageKind> omitted,
    required bool asJson,
  }) {
    if (asJson) {
      console.out.writeln(
        jsonEncode({
          'command': name,
          'applied': applied,
          'target': target,
          'files': plan.files.length + skills,
          'replacements': plan.totalReplacements,
          'renamed': plan.renamed.length,
          'without': [for (final k in omitted) k.dir],
          'vars': vars,
        }),
      );
      return;
    }

    // Relative reads better for the common `frx create foo` in the current
    // directory, and turns into a wall of `../..` for anywhere else.
    final relative = p.relative(target);
    final where = relative.startsWith('..') ? target : relative;
    console.out
      ..writeln(
        applied
            ? '✓ Created "${vars['project_name']}" in $where'
            : 'Dry run — nothing written to $where',
      )
      ..writeln(
        '  ${plan.files.length + skills} files · '
        '${plan.totalReplacements} replacements '
        '· ${plan.renamed.length} path(s) renamed',
      )
      ..writeln(
        '  ${vars['org']}.${vars['project_name']} · "${vars['app_title']}"',
      );

    if (omitted.isNotEmpty) {
      console.out.writeln(
        '  without ${[for (final k in omitted) k.dir].join(', ')} — '
        '`frx add-package <kind>` puts one back',
      );
    }

    if (applied) {
      console.out
        ..writeln()
        ..writeln('Next:')
        ..writeln('  cd $where && flutter pub get');
    }
  }

  /// `my_app` → `My App`.
  String _titleCase(String name) => name
      .split('_')
      .where((w) => w.isNotEmpty)
      .map((w) => w[0].toUpperCase() + w.substring(1))
      .join(' ');
}
