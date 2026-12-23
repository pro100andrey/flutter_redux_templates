/// The tail every mutating command shares: print the plan, guard it, apply it,
/// report.
///
/// What happens *after* a [Changeset] exists, which is this layer's business.
/// `WritingCommand` is the one caller of [runChangeset]: it hands over the
/// [WritePlan] its command built and the [WriteOptions] its command line asked
/// for, and nothing here reads a flag by name. `batch`, `create` and the
/// audit's repairs reach [apply] and [settle] directly: none of them has a plan
/// of its own to print.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../util/console.dart';
import '../util/exit_codes.dart';
import 'build_step.dart';
import 'changeset.dart';
import 'write_report.dart';

/// The line that says a refusal was a collision, and nothing else.
///
/// Exit 70 is every refusal — "not inside a project", "create it with
/// `frx add-package models`", a changeset rolled back — so the editor cannot
/// read "already exists" off the code; it offered an overwrite for all of them,
/// and answering yes re-ran the same refusal with `--force`. This sentence is
/// said only where `--force` is the remedy, and it travels into the generated
/// `contract.ts` so the editor keys on the CLI's own words rather than a copy.
const kOverwriteHint = 'Use --force to overwrite.';

/// Brings a derived artifact up to date once a write has landed — the
/// `docs/flows` export is the one there is.
///
/// Handed in by the caller rather than called from here: what the export is,
/// and how it is read out of the wiring, belong to the tiers above the one that
/// applies a changeset. [report] off is a `--json` run, whose stdout is the one
/// object a consumer parses, so whatever it says goes to stderr.
typedef Refresh = void Function({required bool report});

/// Builds the build_runner step from what was actually written.
///
/// A function rather than a value because the package is sometimes only known
/// afterwards (the generic scaffolders read it off the first written file)
/// and because `remove --kind page` needs a `clean` before its `build`, which
/// no fixed set of fields would have expressed.
typedef DeferredBuild = BuildStep Function(List<String> written);

/// What a command intends to do, handed back rather than performed.
///
/// A command builds one and stops; [runChangeset] applies it. That is what
/// makes the interesting half — which files, which edits, what to say about
/// them — reachable in a test without a process, a workspace teardown, or a
/// captured stdout.
class WritePlan {
  const WritePlan({
    required this.changes,
    required this.header,
    this.narrate,
    this.build,
    this.closing,
    this.relativeTo,
    this.afterApply,
    this.warnings = const [],
  });

  /// This plan with [narrate] or [build] replaced — for a caller that says
  /// more about a plan it did not build, or knows the codegen it did not name.
  WritePlan copyWith({
    void Function()? narrate,
    DeferredBuild? build,
    List<String>? warnings,
  }) => WritePlan(
    changes: changes,
    header: header,
    narrate: narrate ?? this.narrate,
    build: build ?? this.build,
    closing: closing,
    relativeTo: relativeTo,
    afterApply: afterApply,
    warnings: warnings ?? this.warnings,
  );

  /// The whole change, applied together or not at all.
  final Changeset changes;

  /// The line above the plan — `Substate "LogIn"`.
  final String header;

  /// What this command has to say that the file list does not: which facade it
  /// edited, or that it was already wired and skipped.
  ///
  /// Runs between the plan and the preview gate, so the output reads in the
  /// order it always did.
  final void Function()? narrate;

  /// The codegen step, derived from what was actually written.
  ///
  /// Null takes the command's default: for one that offers `--build-runner`,
  /// `WritingCommand` generates in the package the first written file belongs
  /// to. Only a command that needs something else says so — `remove` wants a
  /// clean before the build, and the wiring commands know their package
  /// without reading it off a path.
  final DeferredBuild? build;

  /// Replaces the written count when the command has something better to say —
  /// `add-nav` names the callback the developer still has to hook up.
  final String? closing;

  /// Root the human plan's paths are printed relative to; null is the working
  /// directory, where whoever reads the plan typed the command. A diff's
  /// headers are not among them: they are a format `git apply` reads, and are
  /// always relative to the repo root.
  ///
  /// Only a person reads these. The editor runs every writing command with
  /// `--json` and opens a written file by the absolute path the result
  /// carries, so where these paths start is a matter of reading, not a
  /// contract.
  final String? relativeTo;

  /// What the command still has to do once its changes have landed and been
  /// formatted, before its closing line and its codegen — `rename` prunes the
  /// folders its moves emptied and re-sorts the imports it renamed.
  ///
  /// Outside the transaction, like the formatter: it rolls nothing back. Run
  /// by [settle], in its place in the order, for a single command and for a
  /// batch alike — a batch collects every intent's and settles once.
  final Future<void> Function()? afterApply;

  /// What the command has to say that the reader must not miss: something
  /// asked for that did not happen, or did not happen whole — a public route
  /// the guard's set could not take, a field that was already there.
  ///
  /// Apart from [narrate] because narration is the human report's alone, and
  /// the editor runs every writing command with `--json`: a warning said only
  /// there reached nobody. The human report prints each as a `⚠` line after
  /// the narration; the machine result carries them as `warnings`, present
  /// and possibly empty in both states.
  final List<String> warnings;
}

/// How a command was asked to carry its plan out: its flags, read by the
/// command that declared them and handed over typed.
///
/// Read here by name, a flag was a spelling rather than a meaning. `--force`
/// is "overwrite" on the scaffolders, "retype the field" on `add-field` and
/// "go ahead" on `remove`, and the collision guard took all three for the
/// first.
class WriteOptions {
  const WriteOptions({
    required this.command,
    this.preview,
    this.overwrite,
    this.diff = false,
    this.format = true,
    this.json = false,
    this.buildRunner = false,
  });

  /// The command's own name, which the machine report carries — not the alias
  /// it was typed as.
  final String command;

  /// What the run ends on instead of writing, when it only shows the plan;
  /// null when it writes.
  final String? preview;

  /// Whether a file already there may be replaced. Null when the command
  /// offers no such thing, so a collision is refused without naming a remedy
  /// the command does not take.
  final bool? overwrite;

  /// Print a unified diff of the change.
  final bool diff;

  /// Run `dart format` on what was written.
  final bool format;

  /// Emit the machine report instead of the human one.
  final bool json;

  /// Run build_runner rather than print the command that would.
  final bool buildRunner;
}

/// Prints [plan], guards it, applies it, and reports.
///
/// Handles in one place what the forked copies each handled themselves: the
/// overwrite guard (exit 70), the preview, `--diff`, `dart format`, the
/// `docs/flows` refresh, the written count and the build_runner step. A
/// command's own narration (`+ field: …`, `• already present — skipped`) stays
/// with the command, in [WritePlan.narrate].
///
/// [repoRoot] anchors every diff, human and machine; [refresh] runs after
/// every write it applies.
///
/// **A build that fails after the write keeps the report.** The files are
/// written by then, so the run reports an applied write whatever the build
/// did: `--json` prints its one object with `build.failed` true and
/// `build.error` saying why, and the human report keeps its closing line and
/// adds a `✗` line saying the build is what did not happen, with the command
/// that runs it. The exit is non-zero — build_runner's own code when it ran,
/// [exitFailure] when `dart` could not be started — and `batch` ends the same
/// way over its combined report.
///
/// **A preview that the run would refuse is refused.** The collision guard
/// runs in both, and a preview that passed what `--apply` then refused was a
/// promise the command did not keep: exit [exitFailure], the human preview
/// showing its plan with the blocked changes marked first.
Future<int> runChangeset(
  WritePlan plan,
  WriteOptions options, {
  required Directory repoRoot,
  Refresh? refresh,
}) async {
  final changes = plan.changes;
  final relativeTo = plan.relativeTo;
  final asJson = options.json;
  final build = plan.build;
  // Inside a transaction someone else owns, everything after the write is
  // the owner's — this command's report, its after-steps and its codegen —
  // and the only owner that can take them is a batch. The same test [apply]
  // makes, so the two cannot disagree about whether the write is staged or
  // committed: a command that ran its after-steps inside a plain transaction
  // would run them before anything was committed.
  final owner = currentTransaction;
  if (owner != null && owner is! BatchTransaction) {
    throw StateError(
      'A writing command ran inside a transaction that cannot take its '
      'report, its after-steps and its codegen.',
    );
  }
  final batch = owner as BatchTransaction?;

  if (!asJson) {
    console.out
      ..writeln(plan.header)
      ..writeln();
  }

  // Errors go to stderr in both modes, so a `--json` consumer's stdout stays
  // parseable and the non-zero exit carries the whole truth. What is missing
  // no flag can answer; what exists, `--force` can where the command has it.
  final blocking = [
    for (final c in changes.collisions)
      if (c.missing || options.overwrite != true) c,
  ];
  final refusal = _refusalOf(blocking, overwrite: options.overwrite);

  // A run that writes is refused before anything is read or said about the
  // plan. A human preview shows the plan first, marked where it is blocked,
  // and then refuses as the run would: a preview that passed what `--apply`
  // then refused was a promise the command did not keep. A machine preview
  // refuses as a machine run does, with nothing on stdout.
  if (refusal.isNotEmpty && (options.preview == null || asJson)) {
    refusal.forEach(console.err.writeln);
    return exitFailure;
  }

  // Frozen before anything is applied: a creation's operation and diff are both
  // read off the disk as it stands, so the same snapshot taken afterwards would
  // report every new file as an overwrite of itself. See [WriteReport]. And
  // after the guard, so that a target it refuses is never read at all.
  final report = WriteReport.of(
    changes,
    command: options.command,
    relativeTo: repoRoot.path,
    warnings: plan.warnings,
  );

  if (!asJson) {
    if (changes.isNotEmpty) {
      console.out
        ..writeln('Files:')
        ..write(report.human(from: relativeTo, blocked: blocking))
        ..writeln();
    }

    plan.narrate?.call();
    printWarnings(plan.warnings);

    if (options.diff) {
      // From the repo root whatever [WritePlan.relativeTo] says: a diff
      // header is read by `git apply`, which a header climbing out of the
      // working directory with `..` is not.
      final diff = report.diff(from: repoRoot.path);
      if (diff.isNotEmpty) {
        console.out
          ..write(diff)
          ..writeln();
      }
    }
  }

  if (refusal.isNotEmpty) {
    refusal.forEach(console.err.writeln);
    return exitFailure;
  }
  batch?.reports.add(report);

  if (options.preview case final notice?) {
    // The planned state carries the build step too, so the two states really
    // are one shape. Its outcome fields are facts, not predictions: nothing ran
    // and nothing was handed over, because nothing was applied.
    final formattable = changes.formattable;
    console.out.writeln(
      asJson
          ? report.render(
              applied: false,
              build: build == null || formattable.isEmpty
                  ? null
                  : plannedBuild(build(formattable)),
            )
          : notice,
    );
    return 0;
  }

  if (batch != null) {
    // Staged, and everything after it handed over: the batch settles once
    // for all its intents, and builds once per package.
    final done = await apply(changes, format: options.format);
    if (plan.afterApply case final after?) {
      batch.afterApply.add(after);
    }
    if (build != null && done.written.isNotEmpty) {
      batch.buildSteps.add(build(done.written));
    }
    return 0;
  }

  final transaction = _commit(changes);
  final outcome = await settle(
    transaction,
    format: options.format,
    refresh: refresh,
    report: !asJson,
    afterApply: [?plan.afterApply],
    beforeBuild: asJson
        ? null
        : () => console.out.writeln(
            plan.closing ?? '✓ Wrote ${transaction.written.length} file(s).',
          ),
    builds: [
      if (build != null && transaction.written.isNotEmpty)
        build(transaction.written),
    ],
    buildRunner: options.buildRunner,
  );

  if (asJson) {
    console.out.writeln(report.render(applied: true, build: outcome?.build));
  }
  return outcome?.code ?? 0;
}

/// What the collision guard says about [blocking]: a `✗` line per path, and
/// the remedy where there is one — empty when nothing stands in the way.
///
/// [overwrite] null is a command that offers no `--force` to overwrite with,
/// whose remedy is to clear the way by hand; it rides on the `✗` line, which
/// is the line the editor shows when a preview refuses. Where `--force` is the
/// remedy it is [kOverwriteHint] on a line of its own, the sentence the editor
/// keys its overwrite offer on.
List<String> _refusalOf(List<Collision> blocking, {required bool? overwrite}) {
  final byHand = overwrite == null ? ' Move it away or remove it first.' : '';
  return [
    for (final c in blocking)
      if (c.missing)
        '✗ ${p.relative(c.path)} does not exist.'
      else
        '✗ ${p.relative(c.path)} already exists.$byHand',
    if (overwrite != null && blocking.any((c) => !c.missing)) kOverwriteHint,
  ];
}

/// [warnings] as the human report says them: a `⚠` line each, then a blank
/// line to set them off from what follows.
void printWarnings(List<String> warnings) {
  if (warnings.isEmpty) {
    return;
  }
  for (final w in warnings) {
    console.out.writeln('⚠ $w');
  }
  console.out.writeln();
}

/// The outcome of [apply], so a caller can report without re-deriving it.
typedef Applied = ({List<String> written, List<String> removed});

/// A changeset that did not apply — thrown by [apply] *after* it has put the
/// tree back.
///
/// So a caller has nothing to clean up and one thing to report. The tree is
/// either wholly changed or wholly untouched, and [restoreErrors] is the single
/// exception: a rollback step that itself failed is the one case where neither
/// is true, so it is named rather than swallowed.
class ApplyFailure implements Exception {
  ApplyFailure(this.cause, this.stackTrace, {this.restoreErrors = const []});

  /// What went wrong while applying — normally a [FileSystemException].
  final Object cause;

  final StackTrace stackTrace;

  /// Rollback steps that failed, already formatted for a reader. Empty in the
  /// ordinary case, which is what makes the tree's state knowable.
  final List<String> restoreErrors;

  /// Whether the tree was fully restored.
  bool get rolledBack => restoreErrors.isEmpty;

  String get message => rolledBack
      ? 'could not apply the change — nothing was written: $cause'
      : 'could not apply the change, and the rollback did not fully '
            'succeed: $cause\n'
            '${restoreErrors.map((e) => '  ! $e').join('\n')}';

  @override
  String toString() => message;
}

/// Carries out [plan]: delete, move, write, then format and [refresh] what is
/// derived from the sources.
///
/// [format] and [refresh] are the two cross-cutting steps every mutating
/// command owed and not all of them paid. A caller with a workspace in hand
/// passes the refresh unconditionally — it is a silent no-op when the repo has
/// not opted in, and idempotent when nothing changed, so the alternative (each
/// command deciding whether its edit could have moved a route) is the
/// arrangement that let add and remove disagree.
///
/// **Applies completely or not at all.** Wiring a navigation hop is five edits
/// across two packages, four of which alone leave code that does not compile,
/// so a partial application is this engine's defining risk rather than a corner
/// case. Every step records how to undo itself in the transaction's journal
/// first; a failure unwinds that journal and throws [ApplyFailure], leaving a
/// failed write indistinguishable from a write never attempted.
///
/// **The transaction covers the filesystem changeset only.** [formatFiles], the
/// refresh and (in the caller) codegen run afterwards and roll nothing back —
/// undoing a correct edit because a formatter failed is the worse outcome.
/// They report their own failures instead.
///
/// **A transaction in effect widens the boundary rather than nesting one.**
/// When [currentTransaction] is set, the changeset is staged into it: the post
/// steps are the owner's to run once at the end, and a failure unwinds *the
/// whole transaction* rather than this one changeset. See [WriteTransaction].
///
/// [report] off is a `--json` run: what the post steps have to say goes to
/// stderr, and stdout stays the one object the consumer parses.
Future<Applied> apply(
  Changeset plan, {
  required bool format,
  Refresh? refresh,
  bool report = true,
}) async {
  if (currentTransaction case final joined?) {
    final before = joined.written.length;
    final removedBefore = joined.removed.length;
    // No catch: the batch owns the unwind, and swallowing the failure here
    // would leave it with a half-applied transaction it was told nothing about.
    joined.stage(plan);
    return (
      written: joined.written.sublist(before),
      removed: joined.removed.sublist(removedBefore),
    );
  }

  final transaction = _commit(plan);
  await settle(
    transaction,
    format: format,
    refresh: refresh,
    report: report,
  );

  return (written: transaction.written, removed: transaction.removed);
}

/// [plan] carried out in a transaction of its own: the tree wholly changed,
/// or put back and an [ApplyFailure] thrown.
WriteTransaction _commit(Changeset plan) {
  final transaction = WriteTransaction();
  try {
    transaction.stage(plan);
  } on Object catch (error, stack) {
    throw ApplyFailure(error, stack, restoreErrors: transaction.rollback());
  }
  return transaction;
}

/// What the codegen after a write came to: the report its result carries,
/// and the exit code the run ends on.
typedef BuildOutcome = ({BuildReport build, int code});

/// Everything owed once a transaction's writes have landed, whoever committed
/// them, in the one order that is safe: format what changed, [refresh] what
/// derives from it, let the commands finish what they still owed
/// ([afterApply] — `rename` prunes the folders its moves emptied), say
/// [beforeBuild], and then the [builds].
///
/// One sequence for both committers. [apply] and the single-command tail
/// commit one changeset; `batch` stages every intent and commits at the end.
/// When each ordered the steps after this one itself, the after-steps and the
/// codegen were two copies of one order kept in step by nobody — and the two
/// asked "inside a transaction?" two different ways. The after-steps come
/// before the build because a build reads the tree they tidy; the build comes
/// last because it rolls nothing back and reports on everything before it.
///
/// [builds] run once per package, dependencies first, a failure stopping
/// none of the rest — see [_runBuilds]. Null when there were none.
Future<BuildOutcome?> settle(
  WriteTransaction transaction, {
  required bool format,
  Refresh? refresh,
  bool report = true,
  List<Future<void> Function()> afterApply = const [],
  void Function()? beforeBuild,
  List<BuildStep> builds = const [],
  bool buildRunner = false,
}) async {
  await formatFiles(
    transaction.written,
    enabled: format,
    edited: transaction.edited,
  );
  refresh?.call(report: report);
  for (final after in afterApply) {
    await after();
  }
  beforeBuild?.call();
  return _runBuilds(builds, enabled: buildRunner, report: report);
}

/// One step per package — two substates in `business` are one build, not
/// two — with each package after the ones it depends on.
///
/// A package's codegen reads the packages it depends on, so `app` built
/// before `business` reads a `business` whose generated parts are not there
/// yet. The order the steps were asked in is the order a batch's author
/// thought of them in, and says nothing about that; the pubspecs' `path:`
/// dependencies do. Packages that do not depend on each other keep that
/// order.
List<BuildStep> _byPackage(List<BuildStep> steps) {
  final byPackage = <String, BuildStep>{};
  for (final step in steps) {
    byPackage.putIfAbsent(
      p.normalize(p.absolute(step.packageRoot)),
      () => step,
    );
  }
  final ordered = <String>[];
  final entered = <String>{};
  void visit(String root) {
    // Entered once: a cycle between pubspecs is pub's to report, not a
    // reason to recurse for ever.
    if (!entered.add(root)) {
      return;
    }
    for (final dependency in _pathDependenciesOf(root)) {
      if (byPackage.containsKey(dependency)) {
        visit(dependency);
      }
    }
    ordered.add(root);
  }

  byPackage.keys.forEach(visit);
  return [for (final root in ordered) byPackage[root]!];
}

/// The package roots [root]'s pubspec depends on by `path:`, normalised.
Iterable<String> _pathDependenciesOf(String root) sync* {
  final Object? doc;
  try {
    doc = loadYaml(File(p.join(root, 'pubspec.yaml')).readAsStringSync());
  } on Object {
    // No pubspec, or one frx cannot read: nothing to order by, and the build
    // that follows says what is wrong with it better than this could.
    return;
  }
  if (doc is! YamlMap) {
    return;
  }
  for (final section in const ['dependencies', 'dev_dependencies']) {
    if (doc[section] case final YamlMap entries) {
      for (final spec in entries.values) {
        if (spec case {'path': final String path}) {
          yield p.normalize(p.join(root, path));
        }
      }
    }
  }
}

/// [steps] as a planned result, so a plan and its outcome are one shape.
///
/// `package` and `command` name the first package's step — the human report
/// lists every one.
BuildReport? plannedBuilds(List<BuildStep> steps) {
  final first = _byPackage(steps).firstOrNull;
  return first == null ? null : plannedBuild(first);
}

/// Runs every package's build once, in dependency order, and reports what
/// they did with the exit code of the first that failed.
///
/// A failure does not stop the rest. The write landed either way, and a
/// package whose build was never attempted is one more thing to find out
/// alone: `business` left unbuilt behind a failing `app` was a missing
/// `cart_state.freezed.dart` that nothing mentioned. With more than one
/// package, each one's outcome is said, so a failure in one is not read as
/// all.
///
/// A failure is said here, on stderr in both modes, because this is where
/// the one fact a failed build's own message cannot know is known: the write
/// before it landed.
Future<BuildOutcome?> _runBuilds(
  List<BuildStep> steps, {
  required bool enabled,
  required bool report,
}) async {
  final byPackage = _byPackage(steps);
  if (byPackage.isEmpty) {
    return null;
  }
  // `ran` and `handedToWatch` are aggregated rather than taken from the first
  // package, because they are the load-bearing fields: reporting the first
  // package's outcome would say nothing was handed to a watch while another
  // package's build had been. `package` and `command` name the first.
  var ran = false;
  var handedToWatch = false;
  int? watchPid;
  var code = 0;
  String? error;
  final outcomes = <String>[];
  for (final step in byPackage) {
    final built = await runBuild(step, enabled: enabled, report: report);
    ran |= built.ran;
    handedToWatch |= built.handedToWatch;
    watchPid ??= built.watchPid;
    final package = p.basename(step.packageRoot);
    if (built.error case final failed?) {
      if (error == null) {
        code = built.code;
        error = failed;
      }
      outcomes.add('✗ build failed in $package (exit ${built.code})');
      console.err
        ..writeln('✗ $failed.')
        ..writeln(
          '  The files are written; the build is what did not happen. '
          '${built.ran ? 'Once the error above is fixed' : 'With dart on PATH'}'
          ', run:',
        )
        ..writeln('    ${buildCommandLine(step)}');
    } else if (built.ran) {
      outcomes.add('✓ built $package');
    }
  }
  if (report && enabled && byPackage.length > 1 && outcomes.isNotEmpty) {
    console.out
      ..writeln()
      ..writeln(outcomes.join('\n'));
  }
  return (
    build: (
      package: byPackage.first.packageRoot,
      command: buildCommandLine(byPackage.first),
      ran: ran,
      handedToWatch: handedToWatch,
      watchPid: watchPid,
      failed: error != null,
      error: error,
    ),
    code: code,
  );
}

/// A transaction whole commands join — what `batch` opens around its intents.
///
/// Joining changes what a command owes after its write as well as where the
/// write goes: its report and its codegen step are handed over rather than
/// printed and run, because a batch reports once and builds once. A plain
/// [WriteTransaction] is only a rollback boundary, which is all `create` asks
/// of one.
class BatchTransaction extends WriteTransaction {
  /// Build steps the staged changesets asked for, for the caller to run
  /// **once** after the transaction closes. Codegen is not part of the
  /// transaction: it rolls nothing back, and running it per changeset would run
  /// it eight times.
  final List<BuildStep> buildSteps = [];

  /// Each staged changeset in the machine write format, in order — what a batch
  /// emits as one combined plan.
  ///
  /// Collected by [runChangeset] rather than derived from the transaction,
  /// because a report has to be frozen *before* its changeset is applied:
  /// `create` vs `overwrite` and the diff are both read off the disk as it
  /// stands.
  final List<WriteReport> reports = [];

  /// What the staged commands still have to do, for [settle] to run once the
  /// batch commits — see [WritePlan.afterApply].
  final List<Future<void> Function()> afterApply = [];
}
