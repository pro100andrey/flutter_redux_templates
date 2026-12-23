import 'package:test/test.dart';
import 'package:tools/src/util/text_search.dart';

void main() {
  test('answers as indexOf does', () {
    const sources = [
      '',
      'a',
      'export',
      'an export',
      'expexport',
      'expor',
      'ß e',
    ];
    const words = ['a', 'e', 'export', 'port', 'exporter', 'ß'];
    for (final source in sources) {
      for (final word in words) {
        expect(
          indexOfWord(source, word),
          source.indexOf(word),
          reason: '"$word" in "$source"',
        );
        expect(holdsWord(source, word), source.contains(word));
      }
    }
  });
}
