/// Two questions the readers ask of a name in a parsed file: whether it
/// stands for a value at all, and what the names in a subtree are bound to.
///
/// Parse-only, like the rest of frx: a name is judged by where it is written
/// and what its declaration says, never by a resolved element.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// The access or call [name] is the member name of — `b` in `a.b` or `a?.b`,
/// `f` in `a.f()` or `f()` — or null when [name] stands for a value by
/// itself.
Expression? memberAccessOf(SimpleIdentifier name) => switch (name.parent) {
  final PrefixedIdentifier p when p.identifier == name => p,
  final PropertyAccess p when p.propertyName == name => p,
  final MethodInvocation m when m.methodName == name => m,
  _ => null,
};

/// Whether [name] names a member — the right of a dot, or what a call
/// invokes — rather than standing for a value by itself.
bool isMemberName(SimpleIdentifier name) => memberAccessOf(name) != null;

/// The names [node] binds to one of the types named in [typed]: a parameter
/// or a variable declared as one, or a variable whose initializer
/// [initializedBy] accepts.
///
/// By declaration: a name bound elsewhere and arriving untyped is not seen,
/// which costs a missed reading rather than an invented one.
Set<String> boundNamesIn(
  AstNode node, {
  required Set<String> typed,
  required bool Function(Expression initializer) initializedBy,
}) {
  final v = _BoundNames(typed, initializedBy);
  node.accept(v);
  return v.names;
}

class _BoundNames extends RecursiveAstVisitor<void> {
  _BoundNames(this._types, this._initializedBy);

  final Set<String> _types;
  final bool Function(Expression) _initializedBy;
  final names = <String>{};

  bool _declared(TypeAnnotation? type) =>
      type is NamedType && _types.contains(type.name.lexeme);

  @override
  void visitVariableDeclarationList(VariableDeclarationList node) {
    final declared = _declared(node.type);
    for (final v in node.variables) {
      final initializer = v.initializer;
      if (declared || (initializer != null && _initializedBy(initializer))) {
        names.add(v.name.lexeme);
      }
    }
    super.visitVariableDeclarationList(node);
  }

  @override
  void visitRegularFormalParameter(RegularFormalParameter node) {
    final name = node.name?.lexeme;
    if (name != null && _declared(node.type)) {
      names.add(name);
    }
    super.visitRegularFormalParameter(node);
  }
}
