import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:mold/mold.dart';
import 'package:path/path.dart' as p;

import '../scaffold/package_scaffold.dart';
import '../scaffold/project_identity.dart';
import '../skills/skill_gen.dart';
import '../template/template.g.dart';
import '../util/casing.dart';
import '../util/console.dart';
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
class CreateCommand extends Command<int> with NameArg {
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

  @override
  List<String> get positionals => const ['project_name'];

  /// The new project's identity — the variables `mold.yaml` substitutes —
  /// from [results], refused as a usage error when the name or the org would
  /// break a package or a platform identifier.
  Map<String, String> _identity(ArgResults results) {
    final name = requireArgs(results).single;
    if (!projectNamePattern.hasMatch(name)) {
      usageException(
        '"$name" is not a usable project name. Use lower_snake_case starting '
        'with a letter: it becomes the Dart package name, and every platform '
        'identifier is derived from it.',
      );
    }
    if (projectNameProblem(name) case final problem?) {
      usageException('"$name" cannot name a project: $problem.');
    }

    final org = results.option('org')!;
    if (orgProblem(org) case final problem?) {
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
      'app_title': results.option('title') ?? Casing.parse(name).title,
    };
  }

  @override
  Future<int> run() async {
    final results = argResults!;
    final vars = _identity(results);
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

    final skills = SkillGen(
      runner!.visibleCommands,
    ).files(without: {...without});

    try {
      // The plan holds every file's destination and bytes, so what is refused,
      // left out and reported is decided on the files that will be written, and
      // nothing is written until all of it is settled.
      const mold = Unbundler();
      final plan = mold.plan(
        bytes: base64Decode(kFrxTemplateBase64),
        targetDir: target,
        vars: vars,
        rewrite: without.isEmpty
            ? null
            : (path, bytes) => withoutPackages(without, path, bytes),
        onWarning: (warning) => warnings.add('$warning'),
      );
      final files = {for (final file in plan.files) file.to: file.bytes};

      if (nameTakenIn(files, vars['project_name']!) case final problem?) {
        usageException(
          '"${vars['project_name']}" cannot name a project: $problem.',
        );
      }

      final reached = packageImportersOf(files, without);
      if (reached.isNotEmpty) {
        _refuse(reached, target: target, asJson: asJson);
        return exitFailure;
      }

      final kept = UnpackPlan(
        files: [
          for (final file in plan.files)
            if (!without.any((k) => isUnderPackageDir(k.dir, file.to))) file,
        ],
        manifest: plan.manifest,
        values: plan.values,
        targetDir: plan.targetDir,
      );
      if (applying) {
        await mold.apply(kept, onWarning: (w) => warnings.add('$w'));
        _writeSkills(skills, target: target);
      }

      for (final warning in warnings) {
        console.err.writeln('⚠ $warning');
      }
      _report(
        kept,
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

  /// Writes the agent skill this frx generates into the new project.
  ///
  /// Not in the archive — see `.claude/skills/**` in `mold.yaml` — so a
  /// project's skill describes the binary that made it and the packages it was
  /// made with, and a version bump no longer has to repack the template for its
  /// one-line stamp. No mold substitution to apply: the skill names commands
  /// and files, never the template's identity tokens.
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
}
