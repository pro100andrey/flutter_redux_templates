/// Turns any identifier-ish input — `profile`, `user_profile`, `UserProfile`,
/// `user-profile` — into the case variants the scaffolder needs.
class Casing {
  Casing(this.words);

  factory Casing.parse(String input) {
    if (!_validName.hasMatch(input.trim())) {
      throw const FormatException(
        'name must start with a letter and use only letters, digits, '
        'spaces, _ or -',
      );
    }
    final spaced = input
        // split camelCase / PascalCase boundaries: "userProfile" -> "user
        // Profile", and "HTTPServer" -> "HTTP Server"
        .replaceAllMapped(_caseBoundary, (m) => '${m[1]} ${m[2]}')
        .replaceAllMapped(_capitalRunEnd, (m) => '${m[1]} ')
        // collapse separators to spaces
        .replaceAll(_separators, ' ')
        .trim();

    final words = [
      for (final w in spaced.split(' '))
        if (w.isNotEmpty) w.toLowerCase(),
    ];

    if (words.isEmpty) {
      throw const FormatException('name must contain at least one letter');
    }
    return Casing(words);
  }

  /// Lower-cased words, e.g. `['user', 'profile']`.
  final List<String> words;

  /// A name must start with a letter and contain only letters, digits, and the
  /// separators space / `_` / `-`. Enforced here — the single normalization
  /// seam — so no scaffolder (page templates, connector, actions) can emit a
  /// class name or string literal with an injectable character.
  static final _validName = RegExp(r'^[A-Za-z][A-Za-z0-9 _-]*$');

  /// Where one word ends and the next begins inside `camelCase`.
  static final _caseBoundary = RegExp('([a-z0-9])([A-Z])');

  /// Where a run of capitals gives way to a capitalised word: the last capital
  /// of the run starts that word, so `HTTPServer` is `HTTP Server` and `XAxis`
  /// is `X Axis`.
  ///
  /// This is what lets a one-letter word survive being read back off a class:
  /// `x_axis` is written `XAxis`, and a lookup from `XAxisRoute` to its files
  /// needs `x axis` again, not `xaxis`. Two one-letter words in a row
  /// (`a_b_test` → `ABTest`) still read back as one: Pascal case does not say
  /// where they part.
  static final _capitalRunEnd = RegExp('([A-Z])(?=[A-Z][a-z])');

  /// A run of anything that separates words: `_`, `-`, whitespace.
  static final _separators = RegExp(r'[_\-\s]+');

  /// `user_profile`
  String get snake => words.join('_');

  /// `UserProfile`
  String get pascal => words.map(_capitalize).join();

  /// `User Profile`
  String get title => words.map(_capitalize).join(' ');

  /// `userProfile`
  String get camel {
    final p = pascal;
    return p[0].toLowerCase() + p.substring(1);
  }

  /// These words without a trailing run of [suffix] — `pin` from `pin form
  /// field` — or null when they do not end in it.
  ///
  /// Also null when [suffix] is all there is: stripping a name to no words
  /// leaves nothing to name a class or a file after, and every caller would
  /// rather keep the doubled name than scaffold a nameless one.
  ///
  /// Word by word, never on the rendered text, which is the point of having
  /// words: `transaction` ends in the letters `action` and not in the word.
  Casing? withoutTrailing(List<String> suffix) {
    final keep = words.length - suffix.length;
    if (suffix.isEmpty || keep < 1) {
      return null;
    }
    for (var i = 0; i < suffix.length; i++) {
      if (words[keep + i] != suffix[i]) {
        return null;
      }
    }
    return Casing(words.sublist(0, keep));
  }

  static String _capitalize(String w) => w[0].toUpperCase() + w.substring(1);
}
