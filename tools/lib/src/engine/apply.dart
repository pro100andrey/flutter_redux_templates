/// Carrying a [Changeset] out: the all-or-nothing write, and everything owed
/// once it has landed.
///
/// The audit's repairs come straight here: they have no plan of their own to
/// print.
library;

import 'dart:io';

import '../util/console.dart';
import 'build_step.dart';
import 'changeset.dart';
import 'format.dart';
import 'transaction.dart';
import 'write_report.dart';

/// Brings a derived artifact up to date once a write has landed — the
/// `docs/flows` export is the one there is.
///
/// Handed in by the caller rather than called from here: what the export is,
/// and how it is read out of the wiring, belong to the tiers above the one that
/// applies a changeset. [report] off is a `--json` run, whose stdout is the one
/// object a consumer parses, so whatever it says goes to stderr.
typedef Refresh = void Function({required bool report});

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
/// refresh and codegen run afterwards and roll nothing back —
/// undoing a correct edit because a formatter failed is the worse outcome.
/// They report their own failures instead.
///
/// [report] off is a `--json` run: what the post steps have to say goes to
/// stderr, and stdout stays the one object the consumer parses.
Future<Applied> apply(
  Changeset plan, {
  required bool format,
  Refresh? refresh,
  bool report = true,
}) async {
  final transaction = commit(plan);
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
WriteTransaction commit(Changeset plan) {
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

/// Everything owed once a transaction's writes have landed, in the one order
/// that is safe: format what changed, [refresh] what derives from it, let the
/// command finish what it still owes ([afterApply] — `rename` prunes the
/// folders its moves emptied), say [beforeBuild], and then the [build].
///
/// The after-step comes before the build because a build reads the tree it
/// tidies; the build comes last because it rolls nothing back and reports on
/// everything before it. Null when there was no [build] to run.
Future<BuildOutcome?> settle(
  WriteTransaction transaction, {
  required bool format,
  Refresh? refresh,
  bool report = true,
  Future<void> Function()? afterApply,
  void Function()? beforeBuild,
  BuildStep? build,
  bool buildRunner = false,
}) async {
  await formatFiles(
    transaction.written,
    enabled: format,
    edited: transaction.edited,
  );
  refresh?.call(report: report);
  await afterApply?.call();
  beforeBuild?.call();
  return build == null
      ? null
      : _build(build, enabled: buildRunner, report: report);
}

/// Runs [step] and says what became of it.
///
/// A failure is said here, on stderr in both modes, because this is where the
/// one fact a failed build's own message cannot know is known: the write
/// before it landed.
Future<BuildOutcome> _build(
  BuildStep step, {
  required bool enabled,
  required bool report,
}) async {
  final built = await runBuild(step, enabled: enabled, report: report);
  if (built.error case final failed?) {
    console.err
      ..writeln('✗ $failed.')
      ..writeln(
        '  The files are written; the build is what did not happen. '
        '${built.ran ? 'Once the error above is fixed' : 'With dart on PATH'}'
        ', run:',
      )
      ..writeln('    ${buildCommandLine(step)}');
  }
  return (
    build: (
      package: step.packageRoot,
      command: buildCommandLine(step),
      ran: built.ran,
      handedToWatch: built.handedToWatch,
      watchPid: built.watchPid,
      failed: built.error != null,
      error: built.error,
    ),
    code: built.code,
  );
}
