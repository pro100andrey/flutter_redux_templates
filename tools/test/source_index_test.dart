import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/util/refusal.dart';

import 'support/temp_tree.dart';

/// One place that reads and parses Dart, so the same file is not opened four
/// times in one command — and so "does this have to parse cleanly?" is answered
/// by a rule rather than by whichever call site was written first.
void main() {
  late TempTree tree;
  late SourceIndex index;

  setUp(() {
    tree = TempTree('frx_index_');
    index = SourceIndex();
  });

  group('parsing', () {
    test('reads and parses a file once, however often it is asked for', () {
      final f = tree.put('a.dart', 'class A {}\n');
      for (var i = 0; i < 4; i++) {
        expect(index.unitFor(f).declarations, hasLength(1));
      }
      expect(index.parses, 1);
    });

    test('two files are two parses', () {
      index
        ..unitFor(tree.put('a.dart', 'class A {}\n'))
        ..unitFor(tree.put('b.dart', 'class B {}\n'));
      expect(index.parses, 2);
    });

    test('the same file by a different path spelling is one parse', () {
      tree.put('sub/a.dart', 'class A {}\n');
      index
        ..unitFor(File(p.join(tree.root.path, 'sub', 'a.dart')))
        ..unitFor(File(p.join(tree.root.path, 'sub', '..', 'sub', 'a.dart')));
      expect(index.parses, 1);
    });
  });

  group('strictness', () {
    // The rule the tier had no rule for: a file about to be edited must parse
    // cleanly, because an edit here is a character offset computed against the
    // tree; a file only being reported on must not, because one unparseable
    // file in someone's repo must not take the whole audit down.
    const broken = 'class A { void f( }\n';

    test('a file that does not parse still yields a tree to report on', () {
      expect(index.unitFor(tree.put('a.dart', broken)), isNotNull);
    });

    test('but is refused to a caller computing edit offsets', () {
      // FrxRefusal is the convention the runner renders as `✗ msg`, exit 70 —
      // an ArgumentError here escaped as a stack trace for the most user-facing
      // failure there is.
      expect(
        () => index.snapshotToEdit(tree.put('a.dart', broken)),
        throwsA(isA<FrxRefusal>()),
      );
    });

    test('the refusal names the file and where it first breaks', () {
      // "Does not parse" alone sends the reader looking; the analyzer already
      // said where.
      expect(
        () => index.snapshotToEdit(tree.put('a.dart', broken)),
        throwsA(
          isA<FrxRefusal>().having(
            (r) => r.message,
            'message',
            allOf(contains('a.dart'), contains('(1:')),
          ),
        ),
      );
    });

    test('a clean file is handed to either', () {
      final f = tree.put('a.dart', 'class A {}\n');
      final edit = index.snapshotToEdit(f);
      expect(edit.unit, same(index.unitFor(f)));
      expect(edit.source, 'class A {}\n');
    });

    group('a warning is not a syntax error', () {
      // The parser also reports doc-comment directives it cannot pair — a
      // `{@template}` whose `{@endtemplate}` is on another declaration, an
      // `{@inheritDoc}` dartdoc does not know. Those are warnings about the
      // prose; the tree is exact, and the file compiles.
      const directives = {
        'an unclosed template': '/// {@template app_state}\nclass A {}\n',
        'an unknown directive': '/// {@inheritDoc}\nclass A {}\n',
        'an unopened end tag': '/// {@endtemplate}\nclass A {}\n',
      };
      for (final MapEntry(key: what, value: source) in directives.entries) {
        test('$what is handed to an editor', () {
          expect(
            index.snapshotToEdit(tree.put('a.dart', source)).source,
            source,
          );
        });

        test('$what is not listed as recovered', () {
          index.unitFor(tree.put('a.dart', source));
          expect(index.recovered, isEmpty);
        });
      }
    });
  });

  group('the text pre-filter', () {
    test('does not parse on a miss — the whole point of it', () {
      final f = tree.put('a.dart', 'class A {}\n');
      expect(index.unitIf(f, (s) => s.contains('Select')), isNull);
      expect(index.parses, 0);
    });

    test('parses on a hit', () {
      final f = tree.put('a.dart', 'extension type SelectA(int _s) {}\n');
      expect(index.unitIf(f, (s) => s.contains('Select')), isNotNull);
      expect(index.parses, 1);
    });

    test('a predicate, so a filter can be an and, an or, or either', () {
      // What the placement rules actually ask: `extension` AND `Select`, or
      // `@RoutePage`. A list of needles could express neither.
      final f = tree.put('a.dart', 'extension type SelectA(int _s) {}\n');
      expect(
        index.unitIf(f, (s) => s.contains('extension') && s.contains('Select')),
        isNotNull,
      );
      expect(
        index.unitIf(f, (s) => s.contains('extension') && s.contains('Route')),
        isNull,
      );
    });

    test('a miss then a hit on the same file is one parse', () {
      final f = tree.put('a.dart', 'extension type SelectA(int _s) {}\n');
      index
        ..unitIf(f, (s) => s.contains('nope'))
        ..unitIf(f, (s) => s.contains('Select'))
        ..unitFor(f);
      expect(index.parses, 1);
    });
  });

  group('listing', () {
    test('finds hand-written Dart and skips generated output', () {
      tree
        ..put('lib/a.dart', '')
        ..put('lib/deep/b.dart', '')
        ..put('lib/a.freezed.dart', '')
        ..put('lib/a.g.dart', '')
        ..put('lib/a.gr.dart', '')
        ..put('lib/a.g.theme.dart', '')
        ..put('lib/notes.md', '');
      expect(
        index
            .filesUnder(Directory(p.join(tree.root.path, 'lib')))
            .map((f) => p.basename(f.path)),
        unorderedEquals(['a.dart', 'b.dart']),
      );
    });

    test('hands back generated output when asked — the carcass check', () {
      tree
        ..put('lib/a.dart', '')
        ..put('lib/a.freezed.dart', '');
      expect(
        index
            .filesUnder(
              Directory(p.join(tree.root.path, 'lib')),
              includeGenerated: true,
            )
            .map((f) => p.basename(f.path)),
        unorderedEquals(['a.dart', 'a.freezed.dart']),
      );
    });

    test('lists immediate subdirectories', () {
      tree
        ..put('redux/log_in/models/x.dart', '')
        ..put('redux/session/x.dart', '')
        ..put('redux/loose.dart', '');
      expect(
        index
            .directoriesIn(Directory(p.join(tree.root.path, 'redux')))
            .map((d) => p.basename(d.path)),
        unorderedEquals(['log_in', 'session']),
      );
    });

    test('a directory created after a miss is still found', () {
      final dir = Directory(p.join(tree.root.path, 'flows'));
      expect(index.filesUnder(dir), isEmpty);
      tree.put('flows/a.dart', '');
      expect(index.filesUnder(dir), hasLength(1));
    });

    test('a directory that is not there is empty, not an error', () {
      expect(
        index.filesUnder(Directory(p.join(tree.root.path, 'nope'))),
        isEmpty,
      );
    });
  });

  group('an index is a snapshot', () {
    test('text, tree and existence hold for as long as it does', () {
      final f = tree.put('a.dart', 'class A {}\n');
      final gone = tree.path('b.dart');
      final unit = index.unitFor(f);
      expect(index.exists(f.path), isTrue);
      expect(index.exists(gone), isFalse);

      f.writeAsStringSync('class A {}\nclass B {}\n');
      tree.put('b.dart', '');
      expect(index.unitFor(f), same(unit));
      expect(index.sourceOf(f), 'class A {}\n');
      expect(index.exists(gone), isFalse);
    });

    test('and the next scope reads again, however fast the rewrite', () {
      // The read-compute-write-reread shape a repair has: a write after one
      // scope closes and before the next opens, inside one timestamp tick.
      final f = tree.put('a.dart', 'class A {}\n');
      for (var i = 0; i < 200; i++) {
        final name = i.isEven ? 'B' : 'A';
        f.writeAsStringSync('class $name {}\n');
        expect(
          inSourceIndex(
            () => sourceIndex.unitFor(f).declarations.single.toSource(),
          ),
          contains(name),
          reason: 'rewrite #$i',
        );
      }
    });

    test('outside any scope nothing is held', () {
      final f = tree.put('a.dart', 'class A {}\n');
      expect(sourceIndex.sourceOf(f), 'class A {}\n');
      f.writeAsStringSync('class B {}\n');
      expect(sourceIndex.sourceOf(f), 'class B {}\n');
    });
  });
}
