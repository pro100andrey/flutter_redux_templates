/// `--doc` text as the `///` lines that go above a declaration.
library;

/// [text] as doc comment lines, each ending in a break, unindented — or
/// nothing at all for null, because a comment that only repeats the name under
/// it is worse than none.
///
/// Wrapped to stay inside 80 columns at the deeper of the two places it is
/// written: four spaces in, above a factory parameter. The lines [text] is
/// already in stay apart, a `///` it was given with is not doubled, and a word
/// too long to fit keeps a line of its own.
String docComment(String? text) {
  if (text == null) {
    return '';
  }
  final out = StringBuffer();
  for (final given in text.trim().split(_lineBreak)) {
    final line = given.trimRight().replaceFirst(_slashes, '');
    for (final part in _wrapped(line)) {
      out.writeln(part.isEmpty ? '///' : '/// $part');
    }
  }
  return out.toString();
}

/// Four spaces and `/// ` come off the 80.
const _width = 72;

final _lineBreak = RegExp(r'\r\n|\n|\r');
final _slashes = RegExp(r'^\s*/// ?');

List<String> _wrapped(String line) {
  if (line.length <= _width) {
    return [line];
  }
  final parts = <String>[];
  var part = '';
  for (final word in line.split(' ')) {
    if (part.isNotEmpty && part.length + 1 + word.length > _width) {
      parts.add(part);
      part = word;
    } else {
      part = part.isEmpty ? word : '$part $word';
    }
  }
  return parts..add(part);
}
