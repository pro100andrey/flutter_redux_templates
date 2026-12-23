/// A command that writes files — as a module, not as a convention seventeen
/// commands follow from memory.
///
/// Counted across `lib/src/commands/` before this existed: `--root` declared by
/// hand eighteen times, `--format` nine times with four different help strings,
/// the name-parsing guard thirteen times, and twenty places writing to stderr
/// and returning the failure code by hand rather than through the handler that
/// exists to do exactly that.
///
/// The cross-command invariants were held by a test that walks the registry —
/// `test/frx_command_test.dart` asserts that a command taking `--json` also
/// takes `--root`. That test exists because there was nowhere to put the
/// invariant. Here there is: a command that extends this cannot forget a flag
/// it never declared.
///
/// Every command that writes a plan of its own is built on it — those whose
/// whole output is new files, those that also wire what they wrote into
/// existing source, and `remove` and `rename`, which take away and move. Two
/// write without it: `batch`, which runs other commands inside one transaction
/// and settles and builds once for all of them, and `create`, which unpacks a
/// project where there is no workspace yet to plan against.
library;

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../ast/source_index.dart';
import '../engine/build_step.dart';
import '../engine/write_path.dart';
import '../scaffold/package_scaffold.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';
import 'flow_docs_refresh.dart';
import 'frx_command.dart';
import 'options.dart';

// What `planFor` returns is part of what a command is built on, so a command
// imports the base and has it.
export '../engine/write_path.dart' show WritePlan;

/// Which of the optional writing flags a command takes, and its stance on
/// writing at all.
///
/// `--format`, `--json` and `--root` are not here: every writing command takes
/// all three, and making them optional is how `list-substates` ended up with
/// its own drifted help text for `--root`.
class WriteFlags {
  /// A command that writes when it is run: `--dry-run` shows the plan instead,
  /// and [force] offers `--force` to overwrite what is already there.
  const WriteFlags({
    this.force = true,
    this.diff = false,
    this.buildRunner = false,
  }) : applies = null;

  /// A command that takes something away, so it previews by *default* and
  /// writes on `--apply` — the inverse of `--dry-run`, and a difference in
  /// stance rather than in spelling.
  ///
  /// `--force` is accepted too, unadvertised, as the spelling `--apply`
  /// replaced: for the scaffolders it means "overwrite what is there", and
  /// spelling "actually do it" the same way made `add-page --force` and
  /// `remove --force` opposites. Here it means only that, so it cannot also
  /// let a collision through.
  ///
  /// [applies] finishes the help of `--apply` — `the removal (delete files +
  /// unwire)`.
  const WriteFlags.destructive({
    required String this.applies,
    this.diff = false,
    this.buildRunner = false,
  }) : force = false;

  /// What `--apply` carries out, for its help; null for a command that writes
  /// without being asked twice.
  final String? applies;

  /// Whether this command previews unless told to `--apply`.
  bool get destructive => applies != null;

  /// Overwrite files that already exist.
  final bool force;

  /// Print a unified diff of the change. Only for commands that edit an
  /// existing file: a diff of a file that did not exist is its whole content.
  final bool diff;

  /// Run `build_runner` in the artifact's package afterwards.
  final bool buildRunner;
}

/// What a scaffolder's `--dry-run` ends on, when there is no machine report to
/// print instead.
const _dryRunNotice = 'Dry run — nothing written.';

/// What a destructive command ends on when it has only shown you the plan.
///
/// It cannot say the scaffolders' "dry run": nobody asked for one, and the
/// flag that goes through with it is a different one.
const _previewNotice = 'Preview only — re-run with --apply to apply.';

/// The base every file-writing command is built on.
abstract class WritingCommand extends Command<int> with NameArg {
  WritingCommand() {
    // In the order the since-deleted flag helper used. Declaring them in the
    // base's own reading order instead moved every migrated command's `--help`,
    // which is how this was noticed — `--diff` is the one addition, and no
    // command the helper served takes it.
    //
    // A command's own options come after, which is where all but `add-widget`
    // already put them; that one's help really did change.
    if (!flags.destructive) {
      argParser.addFlag(
        'dry-run',
        negatable: false,
        // "planned files" is what the seven scaffolders said, and it is false
        // for the three that only edit: `add-field` writes no file at all
        // unless you ask for the setter. One text for thirteen commands has to
        // be true of all thirteen.
        help: 'Show the planned changes without writing.',
      );
    }
    if (flags.force) {
      argParser.addFlag(
        'force',
        abbr: 'f',
        negatable: false,
        help: 'Overwrite existing files.',
      );
    }
    if (flags.diff) {
      argParser.addFlag(
        'diff',
        negatable: false,
        help: 'Print a unified diff of the change.',
      );
    }
    argParser
      ..addFlag(
        'format',
        defaultsTo: true,
        help: 'Run `dart format` on the changed files.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: flags.applies == null ? kMachineHelp : kDestructiveMachineHelp,
      )
      ..addOption('root', help: kRootHelp);
    if (flags.buildRunner) {
      argParser.addFlag(
        'build-runner',
        abbr: 'b',
        // Negatable so a command line can say no to a `.frxrc` that says yes:
        // the editor decides the build before it runs a command, and without
        // the negation `"buildRunner": true` overrode its "never".
        help: "Run build_runner in the artifact's package after writing.",
      );
    }
    describeArgs(argParser);
    // After the command's own options, which is where `remove` has always
    // listed them.
    if (flags.applies case final what?) {
      argParser
        ..addFlag(
          'apply',
          abbr: 'a',
          negatable: false,
          help: 'Apply $what. Without it the plan is only previewed.',
        )
        ..addFlag('force', abbr: 'f', negatable: false, hide: true);
    }
  }

  /// Which optional flags this command takes. Override to opt in or out.
  WriteFlags get flags => const WriteFlags();

  /// Adds the command's own options.
  ///
  /// Redeclaring one the base owns throws, which is the invariant made
  /// structural: `args` refuses a duplicate name whichever declaration comes
  /// second. Called after the shared flags only so they read first in
  /// `--help`; a destructive command's `--apply` follows its own options.
  void describeArgs(ArgParser parser) {}

  /// What this command would do to [repo].
  ///
  /// Throw [refuse] for anything the user has to fix first. Return the plan for
  /// everything else; applying it is not this method's business.
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results);

  /// Codegen in whichever package the first written file belongs to.
  ///
  /// What every command that only writes new files wants, and what three of
  /// them had each spelled out below a [WriteFlags.buildRunner] that already
  /// said it — one fact declared twice per command.
  static BuildStep _generateIn(String written) => BuildStep.build(
    FrxWorkspace.packageRootOf(written),
    nextHint: 'generate code',
  );

  /// Refuses the command, naming what the user has to change.
  ///
  /// The one way to say it. `command_runner` renders a [FrxRefusal] as
  /// `✗ <message>` and exits 70; twenty sites used to write to stderr and
  /// return 70 themselves, three of them catching this exception purely to
  /// reprint it with a prefix the central handler does not use.
  Never refuse(String message) => throw FrxRefusal(message);

  /// Refuses unless the optional package [kind] is a member of [repo].
  ///
  /// A target-existence check like the one `add-action` runs on a substate —
  /// not a package to conjure. Writing the file into a directory that is not a
  /// package produced a model that compiled into nothing and a workspace that
  /// still did not resolve it. `add-model` and `add-retrofit` each spelled the
  /// refusal out, and the sentence names the command that puts the package
  /// back, so the two had to agree on it.
  void requirePackage(PackageKind kind, FrxWorkspace repo) {
    if (!kind.existsIn(repo)) {
      refuse(
        'There is no "${kind.dir}" package in this workspace. '
        'Create it with `frx add-package ${kind.dir}`, then run this again.',
      );
    }
  }

  /// A command that writes files writes the names it is given into them.
  /// `remove` and `rename` look theirs up, and say so.
  @override
  bool get createsNames => true;

  /// A usage error, from [planFor] as from [run].
  ///
  /// The usage text `args` appends names the runner's executable, and a
  /// [planFor] called with results a test built has no runner — so it threw a
  /// null check where the command meant to say what was wrong.
  @override
  Never usageException(String message) => runner == null
      ? throw UsageException(message, argParser.usage)
      : super.usageException(message);

  @override
  Future<int> run() async {
    final results = argResults!;
    // The arity first: a command line with a name missing is wrong wherever it
    // is typed, and asked after the workspace it was answered with "no
    // monorepo root" outside one.
    requireArgs(results);
    final repo = FrxWorkspace.locate(startDir: results['root'] as String?);
    // One snapshot of the sources for the whole plan. Outside a scope every
    // lookup reads and parses on its own, and a plan asks the same file more
    // than once: `add-substate` parsed `store.dart` and `app_state.dart` twice
    // apiece, and `add-field` walked `models/lib` once per import it looked
    // up. Around the plan and no further: a listing is a snapshot, and
    // applying the plan is a write.
    final plan = await inSourceIndex(() => planFor(repo, results));
    final written = plan.changes.formattable.firstOrNull;
    return runChangeset(
      plan.copyWith(
        build:
            plan.build ??
            (flags.buildRunner && written != null
                ? _generateIn(written)
                : null),
      ),
      _optionsFor(results),
      repoRoot: repo.root,
      // Always, when the command has a workspace in hand: it is a no-op unless
      // the repo opted into the docs export, and leaving each command to judge
      // whether its edit *could* have moved a route is what let `remove`
      // refresh the docs while `add-substate` did not.
      refresh: flowDocsRefresh(repo),
    );
  }

  /// Whether [results] carry the plan out rather than only show it.
  ///
  /// A destructive command writes on `--apply` or its retired spelling
  /// `--force`; every other one unless `--dry-run`. Read off [flags], so a
  /// command's `--force` means the one thing its stance gives it.
  bool _applying(ArgResults results) => flags.destructive
      ? results.flag('apply') || results.flag('force')
      : !results.flag('dry-run');

  /// What the command line asked for, read off the flags this command
  /// declared — each in the one meaning [flags] gave it.
  ///
  /// `--force` is "overwrite" only when the base declared it. `add-field`
  /// declares its own, meaning "retype the field", and a destructive command's
  /// means "apply"; neither lets a file already there be replaced.
  WriteOptions _optionsFor(ArgResults results) => WriteOptions(
    command: name,
    preview: _applying(results)
        ? null
        : flags.destructive
        ? _previewNotice
        : _dryRunNotice,
    overwrite: flags.force ? results.flag('force') : null,
    diff: flags.diff && results.flag('diff'),
    format: results.flag('format'),
    json: results.flag('json'),
    buildRunner: flags.buildRunner && results.flag('build-runner'),
  );
}
