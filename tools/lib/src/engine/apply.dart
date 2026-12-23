/// Carrying a [Changeset] out: the all-or-nothing write, and everything owed
/// once it has landed.
///
/// `batch`, `create` and the audit's repairs come straight here: none of them
/// has a plan of its own to print.
library;

import 'dart:io';

import 'build_order.dart';
import 'build_step.dart';
import 'changeset.dart';
import 'format.dart';
import 'transaction.dart';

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
/// none of the rest — see [runBuilds]. Null when there were none.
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
  return runBuilds(builds, enabled: buildRunner, report: report);
}
