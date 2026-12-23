import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:test/test.dart';
import 'package:tools/src/ast/ast_edit.dart';
import 'package:tools/src/ast/import_edits.dart';
import 'package:tools/src/util/refusal.dart';

import 'support/parses.dart';

/// The first [T] in [src], so a case can be written as the snippet it is about
/// instead of as offsets.
T _firstOf<T extends AstNode>(String src) {
  final finder = _Finder<T>();
  parseString(content: src, throwIfDiagnostics: false).unit.accept(finder);
  return finder.found!;
}

class _Finder<T extends AstNode> extends GeneralizingAstVisitor<void> {
  T? found;

  @override
  void visitNode(AstNode node) {
    if (found != null) {
      return;
    }
    if (node is T) {
      found = node;
      return;
    }
    super.visitNode(node);
  }
}

void main() {
  group('applyEdits', () {
    test('applies disjoint edits highest-offset-first', () {
      const src = 'abcdef';
      final out = applyEdits(src, [
        const Edit.insert(0, '<'),
        const Edit.replace(2, 4, 'CD'),
        const Edit.insert(6, '>'),
      ]);
      expect(out, '<abCDef>');
    });

    test('a single insert lands at the offset', () {
      expect(applyEdits('ac', [const Edit.insert(1, 'b')]), 'abc');
    });

    test('overlapping edits are refused, naming both ranges', () {
      // Two replaces over one range apply the second to text the first has
      // already moved: a doc line retyped twice read `[Stringk]`.
      expect(
        () => applyEdits('[int]', [
          const Edit.replace(1, 4, 'Task'),
          const Edit.replace(1, 4, 'String'),
        ]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            allOf(contains('[1, 4)'), contains('overlap')),
          ),
        ),
      );
      expect(
        () => applyEdits('abcdef', [
          const Edit.replace(1, 4, ''),
          const Edit.insert(2, 'x'),
        ]),
        throwsStateError,
      );
    });

    test('edits that only touch are not an overlap', () {
      expect(
        applyEdits('abcdef', [
          const Edit.replace(1, 3, 'X'),
          const Edit.replace(3, 5, 'Y'),
          const Edit.insert(5, '|'),
        ]),
        'aXY|f',
      );
    });

    test('insertions at one offset land in the order given', () {
      expect(
        applyEdits('ac', [
          const Edit.insert(1, 'b1'),
          const Edit.insert(1, 'b2'),
        ]),
        'ab1b2c',
      );
      // And one at the start of a replaced range lands before the replacement
      // rather than inside the text it replaces.
      expect(
        applyEdits('abcd', [
          const Edit.replace(1, 3, 'X'),
          const Edit.insert(1, '<'),
        ]),
        'a<Xd',
      );
    });
  });

  group('insertIntoList', () {
    /// Splices [element] into the first collection literal in [src] and returns
    /// the edited source, so each case can be checked by parsing the result
    /// rather than by matching an exact spacing.
    String intoList(String src, String element) {
      final list = _firstOf<ListLiteral>(src);
      return applyEdits(src, [
        insertIntoList(
          elements: list.elements,
          closer: list.rightBracket,
          element: element,
        ),
      ]);
    }

    /// The same for the named parameters of the first factory constructor.
    String intoParams(String src, String element, {String? before}) {
      final params = _firstOf<ConstructorDeclaration>(src).parameters;
      return applyEdits(src, [
        insertIntoList(
          elements: params.parameters,
          closer: params.rightDelimiter ?? params.rightParenthesis,
          element: element,
          before: params.parameters
              .where((p) => p.name?.lexeme == before)
              .firstOrNull,
        ),
      ]);
    }

    test('appends after a last element that has no trailing comma', () {
      // The whole reason this helper exists: `dart format` collapses a short
      // list onto one line, dropping the trailing comma, and inserting at `]`
      // would fuse the new element onto the old one.
      expect(intoList('var x = [a];', 'b'), 'var x = [a, b];');
      expectParses(intoList('var x = [a];', 'b'));
    });

    test('appends after a last element that has one', () {
      expect(intoList('var x = [a,];', 'b'), 'var x = [a, b,];');
    });

    group('beside an element on a line of its own, on a line of its own', () {
      // Appended to that line, three `add-field --no-format` in a row came out
      // as three fields on one line.
      test('at the end', () {
        expect(
          intoList('var x = [\n  a,\n];', 'b'),
          'var x = [\n  a,\n  b,\n];',
        );
      });

      test('at the end, where the last one has no comma', () {
        expect(
          intoList('var x = [\n  a\n];', 'b'),
          'var x = [\n  a,\n  b\n];',
        );
      });

      test('below the comment that ends the last line', () {
        expect(
          intoList('var x = [\n  a, // why a\n];', 'b'),
          'var x = [\n  a, // why a\n  b,\n];',
        );
        expect(
          intoList('var x = [\n  a // why a\n];', 'b'),
          'var x = [\n  a, // why a\n  b\n];',
        );
      });

      test('ahead of one that has to stay last', () {
        const src =
            'class S {\n  const factory S({\n    int? a,\n    int? wait,\n'
            '  }) = _S;\n}\n';
        expect(
          intoParams(src, 'int? b', before: 'wait'),
          contains('    int? a,\n    int? b,\n    int? wait,\n'),
        );
      });

      test('ahead of the comment about that one, not between them', () {
        const src =
            'class S {\n  const factory S({\n    int? a, // why a\n'
            '    // Kept last:\n    // the barrier reads it.\n'
            '    int? wait,\n  }) = _S;\n}\n';
        expect(
          intoParams(src, 'int? b', before: 'wait'),
          contains(
            '    int? a, // why a\n    int? b,\n    // Kept last:\n'
            '    // the barrier reads it.\n    int? wait,\n',
          ),
        );
      });

      test('ahead of one with a doc comment, above the doc', () {
        const src =
            'class S {\n  const factory S({\n    int? a,\n'
            '    /// The barrier.\n    int? wait,\n  }) = _S;\n}\n';
        expect(
          intoParams(src, 'int? b', before: 'wait'),
          contains('    int? b,\n    /// The barrier.\n    int? wait,\n'),
        );
      });
    });

    test('an empty list inserts before the closer', () {
      expect(intoList('var x = [];', 'a'), 'var x = [a,];');
    });

    test('`before` inserts ahead of an element that must stay last', () {
      const src = 'class S { const factory S({int a, int wait}) = _S; }';
      final out = intoParams(src, 'int b', before: 'wait');
      expect(out, contains('int a, int b, int wait'));
      expectParses(out);
    });

    test('falls back to appending when the anchor is absent', () {
      // The AppState wire hits this when the state has no `wait` field. It used
      // to insert at the delimiter and emit `int aint b` — which does not
      // parse.
      const src = 'class S { const factory S({int a}) = _S; }';
      final out = intoParams(src, 'int b', before: 'wait');
      expect(out, contains('int a, int b'));
      expectParses(out);
    });

    test('an empty collection inserts before the closer', () {
      // Reachable for a literal; a parameter list cannot be empty-but-braced
      // (`S({})` is a syntax error), so only collections take this branch.
      expectParses(
        applyEdits('var x = [];', [
          insertIntoList(
            elements: _firstOf<ListLiteral>('var x = [];').elements,
            closer: _firstOf<ListLiteral>('var x = [];').rightBracket,
            element: 'a',
          ),
        ]),
      );
    });
  });

  group('addImports', () {
    test('keeps a package import sorted within the package section', () {
      const src =
          "import 'package:a/a.dart';\n"
          "import 'package:c/c.dart';\n";
      final out = addImports(src, ['package:b/b.dart']).source;
      expect(
        out.indexOf('package:b'),
        allOf(
          greaterThan(out.indexOf('package:a')),
          lessThan(out.indexOf('package:c')),
        ),
      );
    });

    test('a relative import sorts among the relative section', () {
      const src =
          "import 'package:a/a.dart';\n\n"
          "import 'a_foo.dart';\n"
          "import 'c_foo.dart';\n";
      final out = addImports(src, ['b_foo.dart']).source;
      expect(
        out.indexOf('b_foo'),
        allOf(
          greaterThan(out.indexOf('a_foo')),
          lessThan(out.indexOf('c_foo')),
        ),
      );
    });

    test('the first import of a library goes below `library;`', () {
      // Offset 0 put it above the directive, and a `library` directive that
      // is not first does not parse.
      const src = '/// The models.\nlibrary;\n\nclass A {}\n';
      final out = addImports(src, ['package:a/a.dart']).source;
      expect(
        out,
        "/// The models.\nlibrary;\n\nimport 'package:a/a.dart';\n\n"
        'class A {}\n',
      );
      expectParses(out);
    });

    test('and above the exports and parts that must follow it', () {
      const src =
          "library;\n\nexport 'b.dart';\n\npart 'a.g.dart';\n\nclass A {}\n";
      final out = addImports(src, ['package:a/a.dart']).source;
      expect(
        out.indexOf("import 'package:a/a.dart';"),
        allOf(
          greaterThan(out.indexOf('library;')),
          lessThan(out.indexOf('export')),
        ),
      );
      expectParses(out);

      final parted = addImports(
        "part 'a.g.dart';\n\nclass A {}\n",
        ['package:a/a.dart'],
      ).source;
      expect(parted, startsWith("import 'package:a/a.dart';\n\npart"));
      expectParses(parted);
    });

    test('a file with no directives at all takes it at the top', () {
      final out = addImports('class A {}\n', ['package:a/a.dart']).source;
      expect(out, "import 'package:a/a.dart';\nclass A {}\n");
    });

    test('sorts two additions that anchor on the same import', () {
      // Both sort before `freezed_annotation`, so computed against one parse
      // they collide and land in whatever order `applyEdits` broke the tie —
      // which put `fast_immutable_collections` above `collection`.
      const src =
          "import 'package:freezed_annotation/freezed_annotation.dart';\n\n"
          'class TasksState {}\n';
      final out = addImports(src, [
        'package:collection/collection.dart',
        'package:fast_immutable_collections/f.dart',
      ]);
      expect(
        out.source.indexOf('package:collection'),
        allOf(
          lessThan(out.source.indexOf('package:fast_immutable_collections')),
          lessThan(out.source.indexOf('package:freezed_annotation')),
        ),
      );
      expect(out.changes, hasLength(2));
      expectParses(out.source);
    });

    test('keeps the package block above a relative one added beside it', () {
      // The two branches that can name the same offset from different sections:
      // `package:` after the last package import, relative after the last
      // import overall — the same token when the file has only package imports.
      const src = "import 'package:a/a.dart';\n";
      final out = addImports(src, ['package:z/z.dart', '../foo.dart']);
      expect(
        out.source.indexOf('package:z'),
        lessThan(out.source.indexOf('../foo.dart')),
      );
      expectParses(out.source);
    });

    test('skips a uri already imported and reports only what it added', () {
      const src = "import 'package:a/a.dart';\n";
      final out = addImports(src, ['package:a/a.dart', 'package:b/b.dart']);
      expect(out.changes, ["import 'package:b/b.dart';"]);
      expect('package:a/a.dart'.allMatches(out.source), hasLength(1));
    });

    test('an empty uri list leaves the source untouched', () {
      const src = "import 'package:a/a.dart';\n";
      final out = addImports(src, const []);
      expect(out.source, src);
      expect(out.changes, isEmpty);
    });

    group('an import that does not expose the name is not the import', () {
      const fic = 'package:fic/fic.dart';
      const wants = {
        fic: {'ISet'},
      };

      test('a `show` without the name grows it', () {
        final out = addImports(
          "import '$fic' show IList;\n",
          [fic],
          names: wants,
        );
        expect(out.source, "import '$fic' show IList, ISet;\n");
        expect(out.changes, hasLength(1));
      });

      test('a `hide` of the name lets go of it', () {
        expect(
          addImports(
            "import '$fic' hide ISet, IMap;\n",
            [fic],
            names: wants,
          ).source,
          isNot(contains('ISet')),
        );
        expect(
          addImports("import '$fic' hide ISet;\n", [fic], names: wants).source,
          "import '$fic';\n",
        );
      });

      test('one already exposing it is left alone', () {
        const src = "import '$fic' show IList, ISet;\n";
        final out = addImports(src, [fic], names: wants);
        expect(out.source, src);
        expect(out.changes, isEmpty);
      });

      test('a prefixed one exposes nothing bare, so a plain one joins it', () {
        // frx writes every name unqualified; `fic.ISet` is not `ISet`.
        final out = addImports("import '$fic' as fic;\n", [fic]).source;
        expect(out, contains("import '$fic';"));
        expect(out, contains("import '$fic' as fic;"));
        expectParses(out);
      });
    });

    test("an import added after the last keeps that one's comment", () {
      // Spliced at the directive's end, the new line took the comment with it
      // — and an `// ignore:` then silenced the wrong import.
      const src =
          "import 'package:a/a.dart'; // ignore: depend_on_referenced_packages\n"
          '\nclass A {}\n';
      final out = addImports(src, ['package:b/b.dart']).source;
      expect(
        out,
        "import 'package:a/a.dart'; // ignore: depend_on_referenced_packages\n"
        "import 'package:b/b.dart';\n"
        '\nclass A {}\n',
      );
    });

    test('a first import goes below a library doc, not above it', () {
      // With no `library;`, the doc attaches to the first import, and an
      // offset read off that import is the doc's.
      const src = "/// The models.\nimport 'package:b/b.dart';\n";
      final out = addImports(src, ['package:a/a.dart']).source;
      expect(
        out,
        "/// The models.\nimport 'package:a/a.dart';\n"
        "import 'package:b/b.dart';\n",
      );
    });

    group('a file with no directives keeps what has to open it', () {
      test('a language version override', () {
        // Above an import, `// @dart=` is no longer an override at all.
        const src = '// @dart=3.5\nenum E { a }\n';
        final out = addImports(src, ['package:a/a.dart']).source;
        expect(out, startsWith('// @dart=3.5\n'));
        expect(out, contains("import 'package:a/a.dart';"));
        expectParses(out);
      });

      test('a script line', () {
        const src = '#!/usr/bin/env dart\nvoid main() {}\n';
        final out = addImports(src, ['package:a/a.dart']).source;
        expect(out, startsWith('#!/usr/bin/env dart\n'));
        expectParses(out);
      });

      test('a licence header set apart by a blank line', () {
        const src = '// Copyright 2026.\n// MIT.\n\nclass A {}\n';
        final out = addImports(src, ['package:a/a.dart']).source;
        expect(out, startsWith('// Copyright 2026.\n// MIT.\n'));
        expect(
          out.indexOf('import'),
          greaterThan(out.indexOf('MIT')),
        );
      });

      test('but not a comment that belongs to the declaration', () {
        const src = '// Why A exists.\nclass A {}\n';
        final out = addImports(src, ['package:a/a.dart']).source;
        expect(out, "import 'package:a/a.dart';\n$src");
      });
    });
  });

  group('removeDirective', () {
    test('leaves the library doc the first import carried', () {
      const src =
          "/// The models.\nimport 'package:a/a.dart';\n"
          "import 'package:b/b.dart';\n";
      final unit = parseString(content: src, throwIfDiagnostics: false).unit;
      final out = applyEdits(src, [
        removeDirective(src, unit.directives.first),
      ]);
      expect(out, "/// The models.\nimport 'package:b/b.dart';\n");
    });
  });

  group('parameters', () {
    // Every shape a hand-written constructor or factory can have: the
    // editors only ever wrote the all-named one, and every other shape came
    // out as source that does not parse, or as the wrong parameter gone.
    FormalParameterList listOf(String src) =>
        _firstOf<FormalParameterList>(src);

    String insert(
      String params, {
      String? before,
      String element = 'int? x',
    }) {
      final src = 'class C { C$params; }\n';
      final list = listOf(src);
      final anchor = before == null
          ? null
          : list.parameters.firstWhere((p) => p.name?.lexeme == before);
      final out = applyEdits(src, [
        ...insertNamedParameter(list, element, before: anchor),
      ]);
      expectParses(out);
      return out.substring('class C { C'.length, out.length - '; }\n'.length);
    }

    String remove(String params, String name) {
      final src = 'class C { C$params; }\n';
      final list = listOf(src);
      final out = applyEdits(src, [
        removeParameter(
          src,
          list,
          list.parameters.firstWhere((p) => p.name?.lexeme == name),
        ),
      ]);
      expectParses(out);
      return out.substring('class C { C'.length, out.length - '; }\n'.length);
    }

    group('insertNamedParameter', () {
      test('opens a group in an empty list', () {
        expect(insert('()'), '({int? x})');
      });

      test('opens one after a positional parameter, with a comma', () {
        // At `)` with no comma: `(int id{int? x})`.
        expect(insert('(int id)'), '(int id, {int? x})');
      });

      test('after a positional one that has a trailing comma', () {
        // A comma after the group does not parse.
        expect(insert('(int id,)'), '(int id, {int? x})');
      });

      test('joins an existing group', () {
        expect(insert('(int id, {int? a})'), '(int id, {int? a, int? x})');
      });

      test('ahead of a parameter that has to stay last', () {
        expect(
          insert('({int? a, int? key})', before: 'key'),
          '({int? a, int? x, int? key})',
        );
      });

      test('a commented one opens a one-line group up', () {
        // After `int? a, ` a `///` reads as a remark on `a`.
        const element = '/// Why.\nint? x';
        expect(
          insert('({int? a, int? b})', element: element),
          '({\n  int? a,\n  int? b,\n  /// Why.\n  int? x,\n})',
        );
        expect(
          insert('({int? a, int? key})', element: element, before: 'key'),
          '({\n  int? a,\n  /// Why.\n  int? x,\n  int? key,\n})',
        );
        expect(insert('()', element: element), '({\n  /// Why.\n  int? x,\n})');
        expect(
          insert('(int id)', element: element),
          '(int id, {\n  /// Why.\n  int? x,\n})',
        );
      });

      test('one the line has no room for opens it up too', () {
        expect(
          insert('({required int first, required int second, int? third})'),
          '({required int first, required int second, int? third, int? x})',
        );
        expect(
          insert(
            '({required int firstOfAllThem, required int secondOfAllThem})',
          ),
          '({\n  required int firstOfAllThem,\n'
          '  required int secondOfAllThem,\n'
          '  int? x,\n})',
        );
      });

      test('refuses a list with an optional positional group', () {
        // Dart allows `[…]` or `{…}`, never both.
        expect(() => insert('([int? id])'), throwsA(isA<FrxRefusal>()));
      });
    });

    group('removeParameter', () {
      test('a positional one leaves the named group alone', () {
        // Grouped by `isNamed` alone, the positional counted as the last of
        // its group and the named `{…}` went instead.
        expect(
          remove('(int id, {String? fallback})', 'id'),
          '( {String? fallback})',
        );
      });

      test('the last named one takes its group and the comma before it', () {
        expect(remove('(int id, {String? fallback})', 'fallback'), '(int id)');
        expect(remove('({required int a})', 'a'), '()');
      });

      test('the last optional positional one takes its brackets', () {
        // An empty `[]` does not parse.
        expect(remove('([int? id])', 'id'), '()');
        expect(remove('(int a, [int? id])', 'id'), '(int a)');
      });

      test('one of several keeps the group', () {
        expect(remove('({int? a, int? b})', 'a'), '({ int? b})');
      });
    });
  });

  group('removeListItem', () {
    ({String src, AstNode node}) firstParam(String cls) {
      final unit = parseString(content: cls, throwIfDiagnostics: false).unit;
      final c = unit.declarations.whereType<ClassDeclaration>().first;
      final body = c.body as BlockClassBody;
      final ctor = body.members.whereType<ConstructorDeclaration>().first;
      return (src: cls, node: ctor.parameters.parameters.first);
    }

    test('removes a whole own-line element without leaving a blank line', () {
      const src = '''
class C {
  C({
    required int a,
    required int b,
  });
}
''';
      final f = firstParam(src);
      final out = applyEdits(f.src, [removeListItem(f.src, f.node)]);
      expect(out, isNot(contains('int a')));
      expect(out, contains('int b'));
      expect(out, isNot(contains('\n\n  });')));
    });

    test('takes one of the blank lines around it', () {
      const src =
          'class C {\n  C({\n    /// A.\n    int? a,\n\n    /// B.\n'
          '    int? b,\n\n    /// C.\n    int? c,\n  });\n}\n';
      final ctor = _firstOf<ConstructorDeclaration>(src);
      String without(int i) => applyEdits(src, [
        removeListItem(src, ctor.parameters.parameters[i]),
      ]);
      expect(
        without(1),
        'class C {\n  C({\n    /// A.\n    int? a,\n\n    /// C.\n'
        '    int? c,\n  });\n}\n',
      );
      expect(without(0), startsWith('class C {\n  C({\n    /// B.\n'));
      expect(without(2), endsWith('    int? b,\n  });\n}\n'));
    });

    test('takes the comment at the end of its line with it', () {
      // Left there, `// cents` moved up and described the element above.
      const src =
          'class C {\n  C({\n    int? a, // cents\n    int? b,\n  });\n}\n';
      final f = firstParam(src);
      expect(
        applyEdits(f.src, [removeListItem(f.src, f.node)]),
        'class C {\n  C({\n    int? b,\n  });\n}\n',
      );
    });
  });

  group('appendMember', () {
    String append(String src, String member) {
      final body = _firstOf<ClassBody>(src);
      return applyEdits(src, [appendMember(body, member)]);
    }

    test('an empty body gets the member on a line of its own', () {
      // `decl.end - 1` and a text that assumed the `}` opened its own line
      // wrote `{  int get x => 1;\n}` here, under `--no-format`.
      final out = append('mixin Selectors {}\n', 'int get x => 1;');
      expect(out, 'mixin Selectors {\n  int get x => 1;\n}\n');
      expectParses(out);
    });

    test('a closing brace on its own line keeps it', () {
      const src = 'class A {\n  int a = 0;\n}\n';
      expect(
        append(src, '/// Returns x\nint get x => 1;'),
        'class A {\n  int a = 0;\n\n  /// Returns x\n  int get x => 1;\n}\n',
      );
    });

    test('spaced as the members above it are', () {
      expect(
        append('class A {\n  int a = 0;\n  int b = 0;\n}\n', 'int c = 0;'),
        'class A {\n  int a = 0;\n  int b = 0;\n  int c = 0;\n}\n',
      );
      expect(
        append('class A {\n  int a = 0;\n\n  int b = 0;\n}\n', 'int c = 0;'),
        'class A {\n  int a = 0;\n\n  int b = 0;\n\n  int c = 0;\n}\n',
      );
      expect(
        append('class A {\n  void f() {}\n}\n', 'int c = 0;'),
        'class A {\n  void f() {}\n\n  int c = 0;\n}\n',
      );
    });

    test('a blank line already above the brace is not doubled', () {
      expect(
        append('class A {\n  void f() {}\n\n}\n', 'int c = 0;'),
        'class A {\n  void f() {}\n\n  int c = 0;\n}\n',
      );
    });

    test('a one-line body is opened up', () {
      final out = append(
        'extension type E(int _i) { int get a => _i; }\n',
        'int get b => _i;',
      );
      expect(
        out,
        'extension type E(int _i) { int get a => _i;\n  int get b => _i;\n}\n',
      );
      expectParses(out);
    });

    test('a leading blank line sets the member apart', () {
      const src = 'class A {\n  void f() {}\n}\n';
      expect(
        append(src, '\nfinal int x;'),
        'class A {\n  void f() {}\n\n  final int x;\n}\n',
      );
    });

    test('a comment before the brace is kept', () {
      final out = append('class A { /* end */ }\n', 'int get x => 1;');
      expect(out, contains('/* end */'));
      expectParses(out);
    });
  });

  group('removeDeclarations', () {
    const spaced =
        'class A {\n  int a = 0;\n\n  int b = 0;\n\n  int c = 0;\n\n'
        '  int d = 0;\n}\n';

    String without(String src, List<int> indices) {
      final members = _firstOf<BlockClassBody>(src).members;
      final out = applyEdits(
        src,
        removeDeclarations(src, [for (final i in indices) members[i]]),
      );
      expectParses(out);
      return out;
    }

    test('one blank line goes with each, wherever it was', () {
      expect(
        without(spaced, [1]),
        'class A {\n  int a = 0;\n\n  int c = 0;\n\n  int d = 0;\n}\n',
      );
      expect(
        without(spaced, [0]),
        'class A {\n  int b = 0;\n\n  int c = 0;\n\n  int d = 0;\n}\n',
      );
      expect(
        without(spaced, [3]),
        'class A {\n  int a = 0;\n\n  int b = 0;\n\n  int c = 0;\n}\n',
      );
    });

    test('neighbours share the line between them', () {
      expect(
        without(spaced, [1, 2]),
        'class A {\n  int a = 0;\n\n  int d = 0;\n}\n',
      );
      expect(
        without(spaced, [2, 3]),
        'class A {\n  int a = 0;\n\n  int b = 0;\n}\n',
      );
      expect(
        without(spaced, [0, 2]),
        'class A {\n  int b = 0;\n\n  int d = 0;\n}\n',
      );
      expect(without(spaced, [0, 1, 2, 3]), 'class A {\n}\n');
    });

    test('a run with no blank lines keeps having none', () {
      const run = 'class A {\n  int a = 0;\n  int b = 0;\n  int c = 0;\n}\n';
      expect(without(run, [1]), 'class A {\n  int a = 0;\n  int c = 0;\n}\n');
      expect(without(run, [2]), 'class A {\n  int a = 0;\n  int b = 0;\n}\n');
    });

    test('its comments go, and the next one keeps its own', () {
      expect(
        without(
          'class A {\n  /// A.\n  int a = 0; // cents\n\n  /// B.\n'
          '  int b = 0;\n}\n',
          [0],
        ),
        'class A {\n  /// B.\n  int b = 0;\n}\n',
      );
    });

    test('in a file of windows line endings', () {
      expect(
        without(spaced.replaceAll('\n', '\r\n'), [1]),
        'class A {\n  int a = 0;\n\n  int c = 0;\n\n  int d = 0;\n}\n'
            .replaceAll('\n', '\r\n'),
      );
    });
  });

  group('removeListItems', () {
    String without(String src, List<int> indices) {
      final list = _firstOf<ListLiteral>(src);
      return applyEdits(
        src,
        removeListItems(src, [for (final i in indices) list.elements[i]]),
      );
    }

    /// [without] with the spacing a same-line removal leaves dropped: the
    /// command formats what these return, and the elements are the point.
    String squeezed(String src, List<int> indices) =>
        without(src, indices).replaceAll(' ', '');

    test('two adjacent last elements share no comma', () {
      // One at a time, the last element — no trailing comma — takes the comma
      // before it, which is the one its neighbour took; the second splice
      // then ate the `]`.
      final out = without('var x = [a, b, c];', [1, 2]);
      expect(out, 'var x = [a];');
      expectParses(out);
    });

    test('a run in the middle keeps both neighbours', () {
      expect(squeezed('var x = [a, b, c, d];', [1, 2]), 'varx=[a,d];');
    });

    test('runs apart from each other are removed apart', () {
      expect(squeezed('var x = [a, b, c, d, e];', [0, 3, 4]), 'varx=[b,c];');
      expectParses(without('var x = [a, b, c, d, e];', [0, 3, 4]));
    });

    test('whole lines go, however many', () {
      const src = 'var x = [\n  a,\n  b,\n  c,\n];\n';
      final out = without(src, [1, 2]);
      expect(out, 'var x = [\n  a,\n];\n');
    });

    test('the same element named twice is removed once', () {
      final list = _firstOf<ListLiteral>('var x = [a, b];');
      final b = list.elements[1];
      expect(
        applyEdits(
          'var x = [a, b];',
          removeListItems('var x = [a, b];', [b, b]),
        ),
        'var x = [a];',
      );
    });
  });
}
