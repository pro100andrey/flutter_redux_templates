import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:test/test.dart';
import 'package:tools/src/ast/declarations.dart';

void main() {
  ClassBody bodyOf(String source) =>
      classesIn(parseString(content: source).unit).single.body;

  group('member lookups', () {
    final body = bodyOf('''
class A {
  A();
  A.initial();
  int get value => 0;
  set value(int v) {}
  void fromStore() {}
  @override
  bool operator ==(Object other) => false;
}
''');

    test('a getter is found by name, and a method is not one', () {
      expect(getterNamed(body, 'value')?.isGetter, isTrue);
      expect(getterNamed(body, 'fromStore'), isNull);
    });

    test('a method is neither a getter nor a setter', () {
      expect(methodNamed(body, 'fromStore'), isNotNull);
      expect(methodNamed(body, 'value'), isNull);
    });

    test('an operator is a method', () {
      expect(methodNamed(body, '=='), isNotNull);
    });

    test('a named constructor is found, the unnamed one never', () {
      expect(constructorNamed(body, 'initial')?.name?.lexeme, 'initial');
      expect(constructorNamed(body, 'empty'), isNull);
    });
  });
}
