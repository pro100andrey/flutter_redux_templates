/// Which of `dart format`'s changes to an edited file belong to the edit.
///
/// `dart format` takes whole files. Over one that was not formatted to begin
/// with — a longer page width, a column of getters lined up by hand — two new
/// fields came with seven changed lines nobody asked for, and whoever wrote the
/// file put them back. So a file frx *edits* keeps the lines it had: of what
/// the formatter changes, only what it would not have changed before the edit
/// is kept.
library;

/// [edited] with the changes [formatted] makes to it, less the ones
/// [formattedBefore] shows the formatter wanted in [before] already.
///
/// All four are one file: as it was, the same formatted, as frx left it, and
/// that formatted. A file that was formatted before the edit comes out as
/// [formatted] exactly.
String formattedWhereEdited({
  required String before,
  required String formattedBefore,
  required String edited,
  required String formatted,
}) {
  final standing = <String, int>{};
  for (final change in _changesOf(before, formattedBefore)) {
    standing.update(change.key, (n) => n + 1, ifAbsent: () => 1);
  }
  if (standing.isEmpty) {
    return formatted;
  }

  final lines = edited.split('\n');
  final out = <String>[];
  var at = 0;
  for (final change in _changesOf(edited, formatted)) {
    out.addAll(lines.getRange(at, change.start));
    final left = standing[change.key] ?? 0;
    if (left > 0) {
      standing[change.key] = left - 1;
      out.addAll(change.was);
    } else {
      out.addAll(change.now);
    }
    at = change.start + change.was.length;
  }
  out.addAll(lines.getRange(at, lines.length));
  return out.join('\n');
}

/// Lines [was], from line [start], that became [now].
class _LineChange {
  _LineChange(this.start, this.was, this.now, {required this.above});

  final int start;
  final List<String> was;
  final List<String> now;

  /// The line before it, which is what tells one blank line from another.
  final String above;

  /// What makes a change to one text the same change as one to another. By the
  /// lines and not their number, which the edit moved.
  String get key {
    final blank = [...was, ...now].every((line) => line.trim().isEmpty);
    return [if (blank) above, was.join('\n'), now.join('\n')].join('\u0000');
  }

  /// Whether both sides are the same code, so that either can stand in the
  /// file whatever becomes of the other changes.
  ///
  /// The formatter moves whitespace and trailing commas and nothing else, but a
  /// line that recurs — `),` — can pair up with the wrong one of its kind, and
  /// then a change taken alone holds half of an expression.
  bool get isWhole => _code(was) == _code(now);

  static String _code(List<String> lines) =>
      lines.join().replaceAll(_layout, '');

  static final _layout = RegExp(r'[\s,]');
}

/// The changes from [a] to [b], in order, each of them whole.
List<_LineChange> _changesOf(String a, String b) {
  if (a == b) {
    return const [];
  }
  final from = a.split('\n');
  final to = b.split('\n');
  final changes = <_LineChange>[];
  (int, int)? open;
  for (final (:aStart, :aEnd, :bStart, :bEnd) in _hunks(from, to)) {
    final (aFrom, bFrom) = open ?? (aStart, bStart);
    final change = _LineChange(
      aFrom,
      from.sublist(aFrom, aEnd),
      to.sublist(bFrom, bEnd),
      above: aFrom == 0 ? '' : from[aFrom - 1],
    );
    if (change.isWhole) {
      changes.add(change);
      open = null;
    } else {
      open = (aFrom, bFrom);
    }
  }
  if (open case (final aFrom, final bFrom)?) {
    // Never came out even: the rest of the file is one change.
    changes.add(
      _LineChange(
        aFrom,
        from.sublist(aFrom),
        to.sublist(bFrom),
        above: aFrom == 0 ? '' : from[aFrom - 1],
      ),
    );
  }
  return changes;
}

typedef _Hunk = ({int aStart, int aEnd, int bStart, int bEnd});

/// The runs of lines [a] and [b] do not share, by their longest common
/// subsequence.
List<_Hunk> _hunks(List<String> a, List<String> b) {
  var head = 0;
  while (head < a.length && head < b.length && a[head] == b[head]) {
    head++;
  }
  var tail = 0;
  while (tail < a.length - head &&
      tail < b.length - head &&
      a[a.length - 1 - tail] == b[b.length - 1 - tail]) {
    tail++;
  }

  final m = a.length - head - tail;
  final n = b.length - head - tail;
  // common[i][j]: how many lines the last m-i and n-j of the middles share.
  final common = List.generate(m + 1, (_) => List.filled(n + 1, 0));
  for (var i = m - 1; i >= 0; i--) {
    for (var j = n - 1; j >= 0; j--) {
      common[i][j] = a[head + i] == b[head + j]
          ? common[i + 1][j + 1] + 1
          : common[i + 1][j] >= common[i][j + 1]
          ? common[i + 1][j]
          : common[i][j + 1];
    }
  }

  final hunks = <_Hunk>[];
  var i = 0;
  var j = 0;
  while (i < m || j < n) {
    if (i < m && j < n && a[head + i] == b[head + j]) {
      i++;
      j++;
      continue;
    }
    final (fromI, fromJ) = (i, j);
    while ((i < m || j < n) &&
        !(i < m && j < n && a[head + i] == b[head + j])) {
      if (j == n || (i < m && common[i + 1][j] >= common[i][j + 1])) {
        i++;
      } else {
        j++;
      }
    }
    hunks.add((
      aStart: head + fromI,
      aEnd: head + i,
      bStart: head + fromJ,
      bEnd: head + j,
    ));
  }
  return hunks;
}
