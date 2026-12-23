/// What a mutating command *plans to do* to the repo, as a value — and the
/// journal that makes carrying it out all or nothing.
///
/// Every `add-*`/`remove`/`rename` command used to end the same way: print a
/// plan, print a diff, bail on `--dry-run`, write, format, sometimes refresh
/// `docs/flows`, report a count, sometimes run build_runner. A since-deleted
/// helper owned that flow for the commands whose whole output was *new* files,
/// because its `files` parameter was a `Map<String, String>` — a shape with
/// nowhere to put a before/after, a move, or a delete. So every command that
/// edits something existing forked it, and the copies drifted:
///
///   * `--dry-run` was implemented seven times, and twice more spelled as an
///     inverted `--force`, which is why `add-page --force` means *overwrite*
///     while `remove --force` means *write anything at all*;
///   * `remove` refreshed `docs/flows` when deleting a substate and
///     `add-substate` did not, so adding and removing the same artifact had
///     different side effects;
///   * `doctor --fix` skipped `formatFiles` entirely and re-implemented it as a
///     bare `dart format` call, dropping the `.dart` filter and the failure
///     warning.
///
/// A [Changeset] is the missing shape. Commands build one and hand it to
/// `apply` in `write_path.dart`; none of them decides what applying means.
/// What is here is the value and the [WriteTransaction] that stages it — no
/// process, no formatter, no report: those happen after, and elsewhere.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// One planned operation. Sealed so the applier and the report cannot silently
/// ignore a kind added later.
sealed class Change {
  const Change();

  /// The path the operation is *about* — its destination for a [MoveFile],
  /// so that formatting and reporting name the file that ends up on disk.
  String get path;
}

/// Write [content] to [path], creating parent directories. Used both for a new
/// file and for a deliberate overwrite; the report tells them apart by looking
/// at the disk, so the plan says `create` or `overwrite` truthfully.
final class WriteFile extends Change {
  const WriteFile(this.path, this.content);

  @override
  final String path;
  final String content;
}

/// Replace the contents of an existing [path], which currently holds [before].
///
/// Distinct from [WriteFile] only because it carries [before]: that is what
/// makes `--diff` possible without re-reading a file that may already have been
/// written by an earlier change in the same set.
final class EditFile extends Change {
  const EditFile(this.path, {required this.before, required this.after});

  @override
  final String path;
  final String before;
  final String after;

  /// [after] in [before]'s line endings — what is written to disk.
  ///
  /// Every editor splices with `\n`: an import, a list element, a field. Into
  /// a file checked out with `\r\n` that wrote a file of mixed endings, which
  /// `dart format` smoothed over and `--no-format` left for the next diff to
  /// show as every touched line. The file's ending is a fact about the file,
  /// so it is kept here, where every edit is written, rather than taught to
  /// each editor.
  String get written =>
      before.contains('\r\n') ? after.replaceAll(_bareLf, '\r\n') : after;

  static final _bareLf = RegExp('(?<!\r)\n');
}

/// Delete a single file.
final class DeleteFile extends Change {
  const DeleteFile(this.path);

  @override
  final String path;
}

/// Delete a directory and everything under it.
///
/// `add-substate --force` uses this to regenerate a substate folder cleanly, so
/// a `set_value_action.dart` from a previous `--kind` does not linger.
final class DeleteDirectory extends Change {
  const DeleteDirectory(this.path);

  @override
  final String path;
}

/// Move [from] to [path]. Parent directories of the destination are created;
/// emptied parents of the source are *not* pruned — `rename` does that itself,
/// because "is this directory now meaningfully empty" is its question, not one
/// a generic applier can answer.
final class MoveFile extends Change {
  const MoveFile({required this.from, required this.path});

  final String from;

  @override
  final String path;
}

/// A planned set of [Change]s, in the order they will be applied.
class Changeset {
  Changeset([Iterable<Change> changes = const []]) : _changes = [...changes];

  final List<Change> _changes;

  List<Change> get changes => List.unmodifiable(_changes);

  bool get isEmpty => _changes.isEmpty;
  bool get isNotEmpty => _changes.isNotEmpty;

  /// Appends [change]. Returns this, so a command can build a set inline.
  Changeset add(Change change) => this.._changes.add(change);

  /// Appends [change] only when it is not null — the common shape, since most
  /// commands compute an edit that may turn out to be a no-op (an
  /// `EditOutcome` that reports itself `unchanged`).
  Changeset addIf(Change? change) => change == null ? this : add(change);

  /// The files that will exist afterwards, for `dart format`. Deletions are
  /// excluded (there is nothing left to format) and a move contributes its
  /// destination.
  List<String> get formattable => [
    for (final c in _changes)
      if (c is! DeleteFile && c is! DeleteDirectory) c.path,
  ];

  /// What the disk stands in the way of: a [WriteFile] target or [MoveFile]
  /// destination that already exists, and a [MoveFile] source that does not.
  ///
  /// A move is here because `renameSync` replaces its destination without a
  /// word, and a move whose source is gone would throw halfway through the
  /// apply. An [EditFile] is not included: editing an existing file is the
  /// point, not a collision.
  List<Collision> get collisions => [
    for (final c in _changes)
      ...switch (c) {
        WriteFile() when File(c.path).existsSync() => [
          (path: c.path, missing: false),
        ],
        MoveFile() => [
          if (!File(c.from).existsSync()) (path: c.from, missing: true),
          if (File(c.path).existsSync()) (path: c.path, missing: false),
        ],
        _ => const <Collision>[],
      },
  ];
}

/// A path the disk has in the way of a planned change: one that is there and
/// would be replaced, or — `missing` — one a move needs and is not there.
///
/// Only the first kind is something `--force` can answer.
typedef Collision = ({String path, bool missing});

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
