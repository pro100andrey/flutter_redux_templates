/// The tail every mutating command shares: print the plan, guard it, apply it,
/// report.
///
/// What happens *after* a [Changeset] exists, which is this layer's business.
/// `WritingCommand` is the one caller of [runChangeset]: it hands over the
/// [WritePlan] its command built and the [WriteOptions] its command line asked
/// for, and nothing here reads a flag by name.
library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/console.dart';
import '../util/exit_codes.dart';
import 'apply.dart';
import 'build_step.dart';
import 'changeset.dart';
import 'transaction.dart';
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

  final transaction = commit(changes);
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
