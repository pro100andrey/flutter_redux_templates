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
    this.previewOnly,
    this.previewNotice = 'Dry run — nothing written.',
  });

  /// This plan with [narrate] or [build] replaced — for a caller that says
  /// more about a plan it did not build, or knows the codegen it did not name.
  WritePlan copyWith({void Function()? narrate, DeferredBuild? build}) =>
      WritePlan(
        changes: changes,
        header: header,
        narrate: narrate ?? this.narrate,
        build: build ?? this.build,
        closing: closing,
        relativeTo: relativeTo,
        previewOnly: previewOnly,
        previewNotice: previewNotice,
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

  /// Root to print paths relative to.
  final String? relativeTo;

  /// Forces preview mode regardless of `--dry-run`, for the destructive
  /// commands that write only on `--apply`.
  final bool? previewOnly;

  /// What a preview says when there is no machine report to print instead.
  final String previewNotice;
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
/// [repoRoot] anchors the machine report's diffs and enables the `docs/flows`
/// refresh — a no-op unless the repo opted in, and leaving it to each command
/// to decide whether its edit *could* have moved a route is what let `remove`
/// refresh the docs while `add-substate` did not.
Future<int> runChangeset(
  WritePlan plan,
  WriteOptions options, {
  required Directory repoRoot,
}) async {
  final changes = plan.changes;
  final relativeTo = plan.relativeTo;
  final asJson = options.json;
  final build = plan.build;
  // A batch stages every intent into one transaction; inside one, this
  // command's narration, its `--json` line and its codegen all belong to the
  // batch.
  final transaction = currentTransaction;

  // Frozen before anything is applied: a creation's operation and diff are both
  // read off the disk as it stands, so the same snapshot taken afterwards would
  // report every new file as an overwrite of itself. See [WriteReport].
  final report = asJson || transaction != null
      ? WriteReport.of(
          changes,
          command: options.command,
          relativeTo: relativeTo ?? repoRoot.path,
        )
      : null;
  if (transaction != null && report != null) {
    transaction.reports.add(report);
  }

  if (!asJson) {
    console.out
      ..writeln(plan.header)
      ..writeln();
  }

  // Errors go to stderr in both modes, so a `--json` consumer's stdout stays
  // parseable and the non-zero exit carries the whole truth.
  final collisions = changes.collisions;
  if (options.preview == null &&
      collisions.isNotEmpty &&
      options.overwrite != true) {
    for (final f in collisions) {
      console.err.writeln('✗ ${p.relative(f)} already exists.');
    }
    if (options.overwrite != null) {
      console.err.writeln(kOverwriteHint);
    }
    return 70;
  }

  if (!asJson) {
    if (changes.isNotEmpty) {
      console.out
        ..writeln('Files:')
        ..write(changes.describe(from: relativeTo))
        ..writeln();
    }

    plan.narrate?.call();

    if (options.diff) {
      final diff = changes.diff(from: relativeTo);
      if (diff.isNotEmpty) {
        console.out
          ..write(diff)
          ..writeln();
      }
    }
  }

  if (options.preview case final notice?) {
    // The planned state carries the build step too, so the two states really
    // are one shape. Its outcome fields are facts, not predictions: nothing ran
    // and nothing was handed over, because nothing was applied.
    final formattable = changes.formattable;
    console.out.writeln(
      report?.render(
            applied: false,
            build: build == null || formattable.isEmpty
                ? null
                : plannedBuild(build(formattable)),
          ) ??
          notice,
    );
    return 0;
  }

  final done = await apply(
    changes,
    format: options.format,
    repoRoot: repoRoot,
    report: !asJson,
  );

  if (!asJson) {
    console.out.writeln(
      plan.closing ?? '✓ Wrote ${done.written.length} file(s).',
    );
  }

  if (build != null && done.written.isNotEmpty) {
    final step = build(done.written);
    if (transaction != null) {
      // Handed over, not run: codegen is outside the transaction and runs once
      // after it, not once per intent.
      transaction.buildSteps.add(step);
      return 0;
    }

    final built = await runBuild(
      step,
      enabled: options.buildRunner,
      report: !asJson,
    );
    if (report != null) {
      console.out.writeln(
        report.render(applied: true, build: appliedBuild(step, built)),
      );
    }

    return built.code;
  }

  if (report != null) {
    console.out.writeln(report.render(applied: true));
  }

  return 0;
}

/// The build step as a carried-out result: what it was, and what became of it.
///
/// Public for the same reason [plannedBuild] is — `rename` and `batch` build
/// their own changesets and owe the same object.
BuildReport appliedBuild(BuildStep step, Built built) => (
  package: step.packageRoot,
  command: buildCommandLine(step),
  ran: built.ran,
  handedToWatch: built.handedToWatch,
  watchPid: built.watchPid,
);

/// The build step as a planned result: named, with nothing done to it yet.
///
/// Public because `rename` builds its own changeset and needs the same value —
/// the two states are one shape on every writing command, not only on the ones
/// that go through [runChangeset].
BuildReport plannedBuild(BuildStep step) => (
  package: step.packageRoot,
  command: buildCommandLine(step),
  ran: false,
  handedToWatch: false,
  watchPid: null,
);
