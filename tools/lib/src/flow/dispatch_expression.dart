/// Reading the argument of a dispatch: which expressions it stands for, what
/// each one constructs, and the route a navigation names.
library;

import 'package:analyzer/dart/ast/ast.dart';

import '../util/dart_names.dart';
import 'flow_model.dart';
import 'scope.dart';

/// The class an expression constructs, the constructor it names, and the
/// import prefix it was named through.
typedef NamedConstruction = ({
  String className,
  String? constructor,
  String? prefix,
});

/// The action expressions [e] stands for, each with the condition it is
/// dispatched under beyond the enclosing `if` — the branch of a `? :`.
///
/// A local is followed to its initializer, found the way [boundNearby]
/// finds a binding: on the ancestor chain, which is where anything in scope
/// is declared. A name bound any other way — a parameter, a field, a
/// pattern — is left as it is, and becomes an opaque step. [seen] stops a
/// local whose initializer names itself.
Iterable<(Expression, String?)> actionsIn(
  Expression e,
  DispatchKind kind,
  String? condition,
  Set<String> seen,
) sync* {
  switch (e) {
    case ParenthesizedExpression(:final expression):
      yield* actionsIn(expression, kind, condition, seen);
    case ConditionalExpression(
      condition: final test,
      :final thenExpression,
      :final elseExpression,
    ):
      final src = test.toSource();
      final otherwise = _and(condition, '!($src)');
      yield* actionsIn(thenExpression, kind, _and(condition, src), seen);
      yield* actionsIn(elseExpression, kind, otherwise, seen);
    case ListLiteral(:final elements) when kind.takesList:
      for (final element in elements) {
        yield* _elementActions(element, kind, condition, seen);
      }
    case SimpleIdentifier(:final name) when !seen.contains(name):
      final initializer = localInitializer(name, e);
      if (initializer == null) {
        yield (e, condition);
      } else {
        yield* actionsIn(initializer, kind, condition, {...seen, name});
      }
    default:
      yield (e, condition);
  }
}

/// The actions one element of a `dispatchAll` list stands for: an
/// expression, both arms of a collection `if`, the body of a collection
/// `for`, and whatever a spread spreads when that is written in reach.
Iterable<(Expression, String?)> _elementActions(
  CollectionElement element,
  DispatchKind kind,
  String? condition,
  Set<String> seen,
) sync* {
  switch (element) {
    case Expression():
      yield* actionsIn(element, kind, condition, seen);
    case IfElement(
      expression: final test,
      :final thenElement,
      :final elseElement,
    ):
      final src = test.toSource();
      yield* _elementActions(thenElement, kind, _and(condition, src), seen);
      if (elseElement != null) {
        yield* _elementActions(
          elseElement,
          kind,
          _and(condition, '!($src)'),
          seen,
        );
      }
    case ForElement(:final body):
      yield* _elementActions(body, kind, condition, seen);
    case SpreadElement(:final expression):
      yield* actionsIn(expression, kind, condition, seen);
    case NullAwareElement(:final value):
      yield* actionsIn(value, kind, condition, seen);
    default:
    // A map entry: not something a list of actions can hold.
  }
}

String? _and(String? a, String b) => a == null ? b : '$a && $b';

/// The class [e] constructs, the constructor it names and the import
/// prefix it was named through, or null when [e] builds nothing frx can
/// name — a call's result, a value.
///
/// Parse-only, so `SaveAction()` and `save()` are one shape, and a
/// type-cased name is what tells a construction from a call: the convention
/// Dart code keeps and frx already keys on. An import prefix is lower-case
/// and stands in front of the class, `a.SaveAction()`; a factory or a
/// named constructor stands behind it, `GoAction.push()`. `const
/// ResetAction()` is the one spelling the parser *knows* is a constructor.
NamedConstruction? constructionOf(Expression e) => switch (e) {
  InstanceCreationExpression(:final constructorName) => _created(
    constructorName,
  ),
  MethodInvocation(target: null, :final methodName)
      when _isTypeName(methodName.name) =>
    (className: methodName.name, constructor: null, prefix: null),
  MethodInvocation(target: SimpleIdentifier(:final name), :final methodName)
      when _isTypeName(name) =>
    (className: name, constructor: methodName.name, prefix: null),
  MethodInvocation(target: SimpleIdentifier(:final name), :final methodName)
      when _isTypeName(methodName.name) =>
    (className: methodName.name, constructor: null, prefix: name),
  MethodInvocation(
    target: PrefixedIdentifier(:final prefix, :final identifier),
    :final methodName,
  )
      when _isTypeName(identifier.name) =>
    (
      className: identifier.name,
      constructor: methodName.name,
      prefix: prefix.name,
    ),
  _ => null,
};

/// What a `new`/`const` construction names.
///
/// Unresolved, `new SaveAction.clear()` and `new a.SaveAction()` are one
/// shape — a name, a dot, a name — which the parser files as a prefixed
/// type either way; taken at its word, the class of the first would be
/// `clear`. The case of the name in front tells them apart, as it does
/// everywhere here: a class is type-cased and a prefix is not.
NamedConstruction _created(ConstructorName c) {
  final type = c.type.name.lexeme;
  final named = c.name?.name;
  final prefix = c.type.importPrefix?.name.lexeme;
  if (named == null && prefix != null && _isTypeName(prefix)) {
    return (className: prefix, constructor: type, prefix: null);
  }
  return (className: type, constructor: named, prefix: prefix);
}

/// `SaveAction`, `_Started` — an upper-case letter first, past the
/// underscores that make a class private.
bool _isTypeName(String name) =>
    DartNames.isTypeLike(name.replaceFirst(_leadingUnderscores, ''));

final _leadingUnderscores = RegExp('^_+');

/// What a route constructor was handed, source-verbatim and without the
/// `key:` auto_route adds to every generated route — `id: id`. Null when it
/// takes nothing, so a plain route reads no differently than before.
String? routeArgsOf(Expression e) {
  final NodeList<Argument> args;
  if (e is InstanceCreationExpression) {
    args = e.argumentList.arguments;
  } else if (e is MethodInvocation) {
    args = e.argumentList.arguments;
  } else {
    return null;
  }

  final kept = [
    for (final a in args)
      if (!(a is NamedArgument && a.name.lexeme == 'key')) a.toSource(),
  ];

  return kept.isEmpty ? null : kept.join(', ');
}

/// The route type [e] constructs — `LogInRoute` for `const LogInRoute()`,
/// `LogInRoute(id: id)` or `nav.LogInRoute()` — or null when it builds none.
///
/// Off the tree, like the action a dispatch constructs, because the text
/// says too much: `next ?? const HomeRoute()` ends in `Route` before its
/// first `(`, so does a `nextRoute` variable, and an import prefix is not
/// part of the class. A target that is not a construction is not a route
/// frx can name; the hop is kept, with nowhere to point, and the graph
/// says why.
String? routeTypeOf(Expression e) => switch (constructionOf(e)) {
  (:final className, constructor: _, prefix: _)
      when className.endsWith('Route') =>
    className,
  _ => null,
};
