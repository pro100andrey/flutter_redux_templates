import 'package:analyzer/dart/ast/ast.dart';

/// The access or call [name] is the member name of — `b` in `a.b` or `a?.b`,
/// `f` in `a.f()` or `f()` — or null when [name] stands for a value by
/// itself.
///
/// Here rather than beside the flow readers because a view-model's `equals`
/// list asks it too: `user.id` reads `user`, and `id` names nothing in the
/// class that wrote it.
Expression? memberAccessOf(SimpleIdentifier name) => switch (name.parent) {
  final PrefixedIdentifier p when p.identifier == name => p,
  final PropertyAccess p when p.propertyName == name => p,
  final MethodInvocation m when m.methodName == name => m,
  _ => null,
};

/// Whether [name] names a member — the right of a dot, or what a call
/// invokes — rather than standing for a value by itself.
bool isMemberName(SimpleIdentifier name) => memberAccessOf(name) != null;
