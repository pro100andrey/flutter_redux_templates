/// Whether a source file holds a word — the question asked of every file to
/// decide whether it is worth parsing or walking.
library;

/// The offset of the first [word] in [source], or -1.
///
/// `String.indexOf` with a string pattern calls a comparison at every offset,
/// which over every file of a project costs more than the walks it is asked in
/// order to skip. This compares code units in place and only goes further where
/// the first one matches. [word] must not be empty.
int indexOfWord(String source, String word) {
  final first = word.codeUnitAt(0);
  final length = word.length;
  final last = source.length - length;
  for (var i = 0; i <= last; i++) {
    if (source.codeUnitAt(i) != first) {
      continue;
    }
    var j = 1;
    while (j < length && source.codeUnitAt(i + j) == word.codeUnitAt(j)) {
      j++;
    }
    if (j == length) {
      return i;
    }
  }
  return -1;
}

/// Whether [source] holds [word], as `source.contains(word)` says it.
bool holdsWord(String source, String word) => indexOfWord(source, word) >= 0;
