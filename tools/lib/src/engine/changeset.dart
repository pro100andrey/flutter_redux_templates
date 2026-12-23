/// What a mutating command *plans to do* to the repo, as a value.
///
/// Commands build a [Changeset] and hand it to `apply`; none of them decides
/// what applying means. What is here is the value alone — the
/// `WriteTransaction` that stages it lives in `transaction.dart`, and the
/// formatter and the report run after, elsewhere.
library;

import 'dart:io';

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
