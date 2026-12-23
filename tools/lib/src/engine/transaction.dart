/// The [WriteTransaction] that stages a [Changeset] all or nothing, and the
/// journal it unwinds by.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'build_step.dart';
import 'changeset.dart';
import 'write_report.dart';

/// One rollback boundary, across as many changesets as are staged into it.
///
/// A single `apply` is a one-changeset transaction. A batch is the reason this
/// is a value: a batch is not merely fewer keystrokes, it is **one rollback
/// boundary where eight invocations are eight boundaries**, and a failure at
/// the fifth leaves the first four applied.
class WriteTransaction {
  final _journal = _Journal();

  /// Files that exist afterwards, in the order they were written.
  final List<String> written = [];

  /// What each file that was here before the transaction held, by the path it
  /// is at now — an edited one, or a moved one. A file it created or wrote over
  /// is not in it: nothing in that one is anybody else's.
  ///
  /// What tells the formatter whose lines are whose.
  final Map<String, String> edited = {};

  /// Paths removed, in the order they were removed.
  final List<String> removed = [];

  /// Carries out [plan], recording how to undo every step.
  ///
  /// Throws on failure without unwinding — the owner decides, because in a
  /// batch the failure of the fifth changeset has to take the first four with
  /// it.
  void stage(Changeset plan) {
    final changes = plan.changes;
    // Deletes first: `add-substate --force` clears a folder it is about to
    // repopulate, so writing before deleting would throw the new files away.
    // Atomicity makes that order recoverable; it does not reorder it.
    for (final c in changes) {
      switch (c) {
        case DeleteFile():
          final file = File(c.path);
          if (file.existsSync()) {
            _journal.capture(file);
            file.deleteSync();
            removed.add(c.path);
          }
        case DeleteDirectory():
          final dir = Directory(c.path);
          if (dir.existsSync()) {
            _journal.captureTree(dir);
            dir.deleteSync(recursive: true);
            removed.add(c.path);
          }
        case WriteFile():
        case EditFile():
        case MoveFile():
          break;
      }
    }

    for (final c in changes) {
      switch (c) {
        case WriteFile():
          final file = File(c.path);
          _journal
            ..createParents(file)
            ..capture(file);
          file.writeAsStringSync(c.content);
          written.add(c.path);
          edited.remove(c.path);
        case EditFile():
          final file = File(c.path);
          _journal.capture(file);
          file.writeAsStringSync(c.written);
          // The first edit's `before`, whatever a batch does to the file after
          // it; and none for a file the batch itself wrote.
          if (!written.contains(c.path)) {
            edited[c.path] = c.before;
          }
          written.add(c.path);
        case MoveFile():
          final dest = File(c.path);
          _journal
            ..createParents(dest)
            // `renameSync` overwrites its destination, so the victim is
            // captured before the move that replaces it — recorded first so the
            // unwind puts the move back before restoring what it displaced.
            ..capture(dest)
            ..captureMove(from: c.from, to: c.path);
          final moved = File(c.from);
          final was = written.contains(c.from)
              ? edited.remove(c.from)
              : _textOf(moved);
          moved.renameSync(dest.path);
          written.add(c.path);
          if (was != null) {
            edited[c.path] = was;
          }
        case DeleteFile():
        case DeleteDirectory():
          break;
      }
    }
  }

  /// What [file] says, or null when it is not text — a font moved along with
  /// the folder it is in.
  static String? _textOf(File file) {
    if (p.extension(file.path) != '.dart') {
      return null;
    }
    return file.readAsStringSync();
  }

  /// Puts everything back. Returns the steps that failed — empty when the tree
  /// is as it was.
  List<String> rollback() => _journal.rollback();
}

const _transactionKey = #frxTransaction;

/// The transaction `apply` joins, or null when each changeset is its own.
///
/// A zone value for the reason the console is one: `apply` is reached through
/// fifteen commands, and threading a parameter through every one of them would
/// be a larger change than the batch it serves. A zone value is scoped to the
/// body that asked for it and cannot leak into whatever runs next — which a
/// mutable global would, since `dart test` runs a suite's cases on one isolate.
WriteTransaction? get currentTransaction =>
    Zone.current[_transactionKey] as WriteTransaction?;

/// Runs [body] with every `apply` inside it staging into [transaction].
R withTransaction<R>(WriteTransaction transaction, R Function() body) =>
    runZoned(body, zoneValues: {_transactionKey: transaction});

/// The undo log a transaction builds as it goes, unwound in reverse on
/// failure.
///
/// Recorded while applying rather than derived from the plan up front, because
/// a plan says what it *intends* and only the applier knows what it found:
/// whether a write target existed, which parent directories it had to create,
/// what a delete removed.
///
/// That last one is the addition atomicity forced. An [EditFile] carries its
/// `before` and a [MoveFile] knows both ends, but a delete knows only a path,
/// and a path is not something you can restore from — so content is captured
/// here, immediately before the removal. Not when the plan was built: a plan is
/// built before the collision guard and the dry-run gate, so content read that
/// early would be a guess about what the file still held.
///
/// File modes are not restored, only contents and paths. Every file this engine
/// touches is Dart source; a tree that mixes in executables would need `stat`
/// and `chmod`, which are not portable, and no changeset produces one.
class _Journal {
  final List<_Undo> _undo = [];

  /// Records how to put [file] back, whether it currently exists or not — an
  /// absent file is restored by deleting whatever took its place.
  void capture(File file) {
    if (!file.existsSync()) {
      _undo.add((describe: 'remove ${file.path}', run: () => _erase(file)));
      return;
    }
    final was = file.readAsBytesSync();
    _undo.add((
      describe: 'restore ${file.path}',
      run: () => file
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(was),
    ));
  }

  /// Records how to rebuild [dir] and everything under it.
  ///
  /// Empty subdirectories are captured too: the folder a `--force` re-creation
  /// clears may hold one, and "byte-identical" is a claim about the tree, not
  /// only about its files. Links are skipped — no changeset creates one, and
  /// re-creating one blind is how a rollback does damage of its own.
  void captureTree(Directory dir) {
    final dirs = <String>[dir.path];
    final files = <String, List<int>>{};
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      switch (entity) {
        case Directory():
          dirs.add(entity.path);
        case File():
          files[entity.path] = entity.readAsBytesSync();
        default:
          break;
      }
    }
    _undo.add((
      describe: 'restore ${dir.path}${p.separator}',
      run: () {
        for (final d in dirs) {
          Directory(d).createSync(recursive: true);
        }
        for (final entry in files.entries) {
          File(entry.key).writeAsBytesSync(entry.value);
        }
      },
    ));
  }

  /// Records how to undo the move of [from] to [to].
  void captureMove({required String from, required String to}) {
    _undo.add((
      describe: 'move $to back to $from',
      run: () {
        final moved = File(to);
        if (!moved.existsSync()) {
          return;
        }
        File(from).parent.createSync(recursive: true);
        moved.renameSync(from);
      },
    ));
  }

  /// Creates the parent directories of [file], recording the topmost one that
  /// did not exist so the unwind can take the whole branch away with it.
  ///
  /// Called *before* the change's other captures, because the unwind runs
  /// newest first and removing the branch has to be the last thing it does: a
  /// move into a fresh directory is undone by moving the file back out, and a
  /// branch removed first would delete the file the move-back was looking for.
  void createParents(File file) {
    final parent = file.parent;
    if (parent.existsSync()) {
      return;
    }
    var top = parent;
    while (!top.parent.existsSync() && top.parent.path != top.path) {
      top = top.parent;
    }
    parent.createSync(recursive: true);
    _undo.add((
      describe: 'remove ${top.path}${p.separator}',
      run: () {
        if (top.existsSync()) {
          top.deleteSync(recursive: true);
        }
      },
    ));
  }

  /// Unwinds every recorded step, newest first. Returns the steps that failed —
  /// empty when the tree is back to what it was.
  ///
  /// Every step is attempted even after one fails: a second failure is more
  /// information, and stopping early would strand parts of the tree that the
  /// remaining steps could still have put back.
  List<String> rollback() {
    final failed = <String>[];
    for (final step in _undo.reversed) {
      try {
        step.run();
      } on Object catch (e) {
        failed.add('could not ${step.describe}: $e');
      }
    }
    return failed;
  }

  static void _erase(File file) {
    if (file.existsSync()) {
      file.deleteSync();
    }
  }
}

/// One reversal: what it does, phrased for a reader, and the doing of it.
typedef _Undo = ({String describe, void Function() run});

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
  /// Collected by `runChangeset` rather than derived from the transaction,
  /// because a report has to be frozen *before* its changeset is applied:
  /// `create` vs `overwrite` and the diff are both read off the disk as it
  /// stands.
  final List<WriteReport> reports = [];

  /// What the staged commands still have to do, for `settle` to run once the
  /// batch commits — see `WritePlan.afterApply`.
  final List<Future<void> Function()> afterApply = [];
}
