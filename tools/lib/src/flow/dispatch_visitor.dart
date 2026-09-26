/// Finding every `dispatch*(...)` in a subtree — and in the functions of the
/// same file it calls out to.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/member_access.dart';
import '../util/dart_names.dart';
import 'flow_model.dart';

/// The class an expression constructs, the constructor it names, and the
/// import prefix it was named through.
typedef _Construction = ({
  String className,
  String? constructor,
  String? prefix,
});

/// Every function-like declaration in a unit that a callback could be built by,
/// keyed by name: the members of every class, and the top-level functions.
///
/// Parse-only, so this is a name table and not a resolution. Two members with
/// the same name in two classes of one file collapse into one entry — the last
/// wins. That is the same ambiguity the rest of the flow reader already lives
/// with (`Foo()` cannot be told from a function call either), and the shape it
/// mis-resolves — one connector file declaring two factories with a same-named
/// private helper — puts both helpers in the same view-model anyway.
Map<String, AstNode> localFunctionBodies(CompilationUnit unit) {
  final out = <String, AstNode>{};
  for (final decl in unit.declarations) {
    if (decl is FunctionDeclaration) {
      out[decl.name.lexeme] = decl.functionExpression.body;
    } else if (decl is ClassDeclaration) {
      for (final member in decl.body.members) {
        if (member is MethodDeclaration) {
          out[member.name.lexeme] = member.body;
        }
      }
    }
  }
  return out;
}

/// Reports every variable a destructuring pattern declares.
///
/// `for (final (i, t) in rows.indexed)` is the shape that made this necessary:
/// both `i` and `t` are bindings, and either could shadow a method the walk
/// would otherwise follow into.
class _PatternVariables extends RecursiveAstVisitor<void> {
  _PatternVariables(this.onName);

  final void Function(String) onName;

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) {
    onName(node.name.lexeme);
    super.visitDeclaredVariablePattern(node);
  }
}

/// Collects every `dispatch*(...)` inside whatever it is pointed at, **and
/// inside the members it calls out to**.
///
/// [_root] bounds the upward walks (condition / trigger) so they never escape
/// the subtree we were handed.
///
/// ## Why it follows calls
///
/// A view-model field's value is not always written where the field is. The
/// moment a list row needs a callback, the row gets built by a helper:
///
/// ```dart
/// ItemVm _item(TaskView task) =>
///     ItemVm(id: task.id.value, onTap: () => dispatch(OpenTaskAction(...)));
///
/// @override
/// _Vm fromStore() =>
///     _Vm(view: ViewVm(tasks: [for (final t in rows) _item(t)]));
/// ```
///
/// Reading only the subtree of the `_Vm` argument finds no dispatch here, so
/// the region reports no interactions — and a region with no interactions gets
/// no lane, so it leaves the diagram entirely. The loss is silent and it is not
/// small: measured on one page, six of eleven regions were missing, and the
/// nine dispatches that went with them were the ones the map is read for.
///
/// [_locals] is the name table to follow into; without one this reads a single
/// subtree exactly as it used to. [_visited] is shared down the recursion, so a
/// helper reached twice is read once and two helpers calling each other
/// terminate.
///
/// ## Why a name is not enough
///
/// The table is keyed by name and the file is parsed, not resolved, so a name
/// standing in the source is not evidence that it refers to the declaration of
/// that name. Anything nearer binds first:
///
/// ```dart
/// void reset() => dispatch(ResetAction());       // a method
/// _Vm fromStore() {
///   final reset = 'label';                       // …and a local that shadows it
///   return _Vm(caption: reset);                  // NOT a dispatch
/// }
/// ```
///
/// Following that produced a use case for `caption` dispatching `ResetAction`,
/// which no run of the program can do. That is worse than the gap this class
/// was written to close: a missing region is a map that is short, and an
/// invented one is a map that is wrong, and only the second survives being
/// checked against the code. So a name is followed only when nothing between it
/// and the unit root binds it — [_boundNearby].
class DispatchVisitor extends RecursiveAstVisitor<void> {
  DispatchVisitor([this._root, this._locals = const {}, Set<String>? visited])
    : _visited = visited ?? <String>{};

  final AstNode? _root;
  final Map<String, AstNode> _locals;
  final Set<String> _visited;
  final steps = <DispatchStep>[];

  /// Source offsets of the `dispatch*(` call sites [steps] came from.
  ///
  /// The identity of a dispatch is where it is written, and the accounting in
  /// `FlowReader.read` needs exactly that. Counting [steps] instead compared a
  /// tally of *attributions* against a tally of *call sites*: one helper
  /// reached from two `_Vm` fields is two attributions of one site, which made
  /// the subtraction go negative and swallow a real gap elsewhere in the same
  /// file — the failure `UntracedDispatch` exists to prevent, reintroduced
  /// inside it.
  final callSites = <int>{};

  /// Read [name]'s body, if it is a local function we have not been through.
  ///
  /// The nested visitor is rooted at that body rather than at ours: `trigger`
  /// and `condition` are read by walking up from the dispatch, and the answer
  /// that matters is the one local to where the closure is written — `onTap`
  /// for the example above, which is inside the helper and not visible from the
  /// call site.
  void _follow(String name, AstNode at) {
    final body = _locals[name];
    if (body == null || _boundNearby(name, at)) {
      return;
    }

    if (!_visited.add(name)) {
      return;
    }

    final v = DispatchVisitor(body, _locals, _visited);
    body.accept(v);
    steps.addAll(v.steps);
    callSites.addAll(v.callSites);
  }

  /// Whether [name] is bound by something between [at] and the unit root.
  ///
  /// Parameters, local variables, pattern variables, catch clauses, loop
  /// variables — every binder Dart lets shadow a member with. Walking outwards
  /// is enough because a binding that is not on this ancestor chain is not in
  /// scope here, and a member the chain does not shadow is the one the name
  /// means.
  static bool _boundNearby(String name, AstNode at) {
    for (AstNode? n = at; n != null; n = n.parent) {
      if (_bindsIn(n, name)) {
        return true;
      }
    }
    return false;
  }

  static bool _bindsIn(AstNode node, String name) {
    if (node is FunctionExpression) {
      return _inParams(node.parameters, name);
    }

    if (node is MethodDeclaration) {
      return _inParams(node.parameters, name);
    }

    if (node is FunctionDeclaration) {
      return _inParams(node.functionExpression.parameters, name);
    }

    if (node is CatchClause) {
      return node.exceptionParameter?.name.lexeme == name ||
          node.stackTraceParameter?.name.lexeme == name;
    }

    if (node is Block) {
      // A `var`/`final` anywhere in the enclosing block, not only before this
      // point: Dart hoists local declarations over their whole block, so a name
      // declared later still shadows the member here (and referring to it early
      // is a compile error, not a call to the member).
      for (final statement in node.statements) {
        if (statement is VariableDeclarationStatement &&
            statement.variables.variables.any((v) => v.name.lexeme == name)) {
          return true;
        }

        if (statement is FunctionDeclarationStatement &&
            statement.functionDeclaration.name.lexeme == name) {
          return true;
        }
        // `final (reset, _) = pair;` — a destructuring declaration binds every
        // variable in its pattern, and reads exactly like the `final reset = …`
        // one statement up. Missing it left the walk following `reset` into a
        // method of that name and inventing a use case for the field it was
        // handed to, which is the failure this whole guard exists to prevent.
        if (statement is PatternVariableDeclarationStatement &&
            _patternBinds(statement.declaration.pattern, name)) {
          return true;
        }
      }
    }
    // `if (label case final reset?)` and the `case` arms of a switch: the
    // pattern's variables are in scope for the branch, and the branch is where
    // the reference sits.
    if (node is IfStatement) {
      final caseClause = node.caseClause;
      if (caseClause != null &&
          _patternBinds(caseClause.guardedPattern.pattern, name)) {
        return true;
      }
    }
    if (node is SwitchPatternCase) {
      return _patternBinds(node.guardedPattern.pattern, name);
    }

    if (node is SwitchExpressionCase) {
      return _patternBinds(node.guardedPattern.pattern, name);
    }

    if (node is ForStatement) {
      return _loopBinds(node.forLoopParts, name);
    }

    if (node is ForElement) {
      return _loopBinds(node.forLoopParts, name);
    }

    return false;
  }

  /// Whether a `for` — statement or collection element, the two carry the same
  /// loop parts — declares [name].
  static bool _loopBinds(ForLoopParts parts, String name) {
    if (parts is ForPartsWithDeclarations) {
      return parts.variables.variables.any((v) => v.name.lexeme == name);
    }

    if (parts is ForEachPartsWithDeclaration) {
      return parts.loopVariable.name.lexeme == name;
    }

    if (parts is ForEachPartsWithPattern) {
      return _patternBinds(parts.pattern, name);
    }

    return false;
  }

  static bool _inParams(FormalParameterList? params, String name) =>
      params?.parameters.any((p) => p.name?.lexeme == name) ?? false;

  /// Any variable a destructuring pattern introduces —
  /// `for (final (i, t) in …)` binds both `i` and `t`.
  static bool _patternBinds(AstNode pattern, String name) {
    var found = false;
    pattern.accept(_PatternVariables((n) => found |= n == name));
    return found;
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final kind = DispatchKind.parse(node.methodName.name);
    // A view-model calls `dispatch(...)` bare; a service holds the store and
    // calls `_store.dispatch(...)`. Both dispatch. The target is required to be
    // a plain reference so that only something *named* like a store qualifies —
    // it keeps `whatever().dispatch(...)` out without needing to resolve types.
    final target = node.target;
    if (kind != null && (target == null || _isPlainReference(target))) {
      steps.addAll(_stepsFrom(node, kind));
      callSites.add(node.offset);
    } else if (target == null) {
      // `_item(task)` — a helper on the factory, or a top-level one. Also the
      // shape a constructor call takes without resolution, which is why the
      // name table decides: only something this file declares as a function is
      // followed.
      _follow(node.methodName.name, node);
    }
    super.visitMethodInvocation(node);
  }

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    // A tear-off — `onTap: _openTask` — is the same hop with the parentheses
    // left off, and loses the dispatch the same way.
    //
    // Guarded down to identifiers that stand for themselves. The `methodName`
    // of an invocation is handled above; either side of a `.` belongs to
    // something else — the right-hand side is a member of another object, and
    // the left-hand side is that object, so `session.userName` beside a
    // `session()` method is not a call to it.
    //
    // An argument *label* needs no guard: `onTap:` is a token on the
    // [NamedArgument], not an identifier node, so it never arrives here.
    final parent = node.parent;
    final isReceiver =
        (parent is PrefixedIdentifier && parent.prefix == node) ||
        (parent is MethodInvocation && parent.target == node);
    if (!isMemberName(node) && !isReceiver) {
      _follow(node.name, node);
    }

    super.visitSimpleIdentifier(node);
  }

  /// The argument holding the action.
  ///
  /// The first, normally: `dispatch(SaveAction())`. `StoreProvider` takes the
  /// context first — `StoreProvider.dispatch<AppState>(context, SaveAction())`
  /// — and reading argument zero there names `context` as the action
  /// dispatched. The call was recognised all along; what it resolved to was the
  /// wrong node, so the action really being dispatched was reported as reached
  /// by nobody.
  ///
  /// Keyed on the class name rather than on a shape heuristic: this is
  /// async_redux's own static API, and `StoreProvider.dispatch` is the whole
  /// list of ways to get a store from a `BuildContext`.
  static Expression? _actionArgumentOf(MethodInvocation node) {
    final args = node.argumentList.arguments.whereType<Expression>().toList();
    final target = node.target;
    final at = target is SimpleIdentifier && target.name == 'StoreProvider'
        ? 1
        : 0;
    return at < args.length ? args[at] : null;
  }

  /// Whether [e] names something rather than computing it — `store`,
  /// `widget.store`, `this`, `this.store`. What a dispatch may be called on.
  ///
  /// Only a bare name used to qualify, so `widget.store.dispatch(…)` in a
  /// `State` and `this.dispatch(…)` in a factory were not dispatches at all,
  /// and what they dispatched read as reached by nobody. A chain of names is
  /// still a reference; a call anywhere in it is not.
  static bool _isPlainReference(Expression e) => switch (e) {
    SimpleIdentifier() || PrefixedIdentifier() || ThisExpression() => true,
    PropertyAccess(target: final t?) => _isPlainReference(t),
    _ => false,
  };

  /// One step per action the call can dispatch.
  ///
  /// Usually one. `dispatchAll([A(), B()])` dispatches each element, and was
  /// read as one dispatch of a class spelled `[A(), B()]`; `dispatch(x ? D()
  /// : E())` dispatches either, and neither was seen; `final a = F();
  /// dispatch(a);` dispatches what the local was built from. Each of those
  /// left real actions on the orphan list — see [_actionsIn].
  List<DispatchStep> _stepsFrom(MethodInvocation node, DispatchKind kind) {
    final arg = _actionArgumentOf(node);
    if (arg == null) {
      return [_stepFor(node, kind, null, null)];
    }
    return [
      for (final (e, condition) in _actionsIn(arg, kind, null, {}))
        _stepFor(node, kind, e, condition),
    ];
  }

  /// The action expressions [e] stands for, each with the condition it is
  /// dispatched under beyond the enclosing `if` — the branch of a `? :`.
  ///
  /// A local is followed to its initializer, found the way [_boundNearby]
  /// finds a binding: on the ancestor chain, which is where anything in scope
  /// is declared. A name bound any other way — a parameter, a field, a
  /// pattern — is left as it is, and becomes an opaque step. [seen] stops a
  /// local whose initializer names itself.
  static Iterable<(Expression, String?)> _actionsIn(
    Expression e,
    DispatchKind kind,
    String? condition,
    Set<String> seen,
  ) sync* {
    switch (e) {
      case ParenthesizedExpression(:final expression):
        yield* _actionsIn(expression, kind, condition, seen);
      case ConditionalExpression(
        condition: final test,
        :final thenExpression,
        :final elseExpression,
      ):
        final src = test.toSource();
        final otherwise = _and(condition, '!($src)');
        yield* _actionsIn(thenExpression, kind, _and(condition, src), seen);
        yield* _actionsIn(elseExpression, kind, otherwise, seen);
      case ListLiteral(:final elements) when kind.takesList:
        for (final element in elements) {
          yield* _elementActions(element, kind, condition, seen);
        }
      case SimpleIdentifier(:final name) when !seen.contains(name):
        final initializer = _localInitializer(name, e);
        if (initializer == null) {
          yield (e, condition);
        } else {
          yield* _actionsIn(initializer, kind, condition, {...seen, name});
        }
      default:
        yield (e, condition);
    }
  }

  /// The actions one element of a `dispatchAll` list stands for: an
  /// expression, both arms of a collection `if`, the body of a collection
  /// `for`, and whatever a spread spreads when that is written in reach.
  static Iterable<(Expression, String?)> _elementActions(
    CollectionElement element,
    DispatchKind kind,
    String? condition,
    Set<String> seen,
  ) sync* {
    switch (element) {
      case Expression():
        yield* _actionsIn(element, kind, condition, seen);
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
        yield* _actionsIn(expression, kind, condition, seen);
      case NullAwareElement(:final value):
        yield* _actionsIn(value, kind, condition, seen);
      default:
      // A map entry: not something a list of actions can hold.
    }
  }

  static String? _and(String? a, String b) => a == null ? b : '$a && $b';

  /// The initializer of the local [name] as seen from [at], or null when the
  /// nearest binding of it is not a local with one.
  static Expression? _localInitializer(String name, AstNode at) {
    for (var n = at.parent; n != null; n = n.parent) {
      if (n is Block) {
        for (final statement in n.statements) {
          if (statement is! VariableDeclarationStatement) {
            continue;
          }
          for (final v in statement.variables.variables) {
            if (v.name.lexeme == name) {
              return v.initializer;
            }
          }
        }
      }
      // Anything else binding the name nearer in — a parameter, a loop or
      // pattern variable — is what it means here, and it has no initializer
      // to follow.
      if (_bindsIn(n, name)) {
        return null;
      }
    }
    return null;
  }

  DispatchStep _stepFor(
    MethodInvocation node,
    DispatchKind kind,
    Expression? arg,
    String? branch,
  ) {
    final built = arg == null ? null : _constructionOf(arg);
    String? route;
    String? routeArgs;
    // A factory such as `GoAction.push(const LogInRoute())` says where it goes
    // in its first argument.
    if (arg is MethodInvocation && arg.target != null) {
      final inner = arg.argumentList.arguments
          .whereType<Expression>()
          .firstOrNull;
      if (inner != null) {
        route = _routeTypeOf(inner);
        if (route != null) {
          routeArgs = _routeArgsOf(inner);
        }
      }
    }
    // A value rather than something built where it is dispatched — see
    // [DispatchStep.opaque]. A navigation is not one: its route says where it
    // goes, whatever built it.
    final opaque = built == null && route == null;

    return DispatchStep(
      kind: kind,
      target: switch (arg) {
        null => '?',
        _ when opaque => arg.toSource(),
        // Spelled off what it constructs rather than read as source, which
        // carried the keyword — `const ResetAction()` is not the name of
        // anything.
        _ when built != null => [
          ?built.prefix,
          built.className,
          ?built.constructor,
        ].join('.'),
        MethodInvocation(target: final receiver?, :final methodName) =>
          '${receiver.toSource()}.${methodName.name}',
        MethodInvocation(:final methodName) => methodName.name,
        _ => arg.toSource(),
      },
      className: built?.className,
      constructor: built?.constructor,
      prefix: built?.prefix,
      route: route,
      routeArgs: routeArgs,
      awaited: node.parent is AwaitExpression,
      condition: switch ((_enclosingCondition(node), branch)) {
        (final outer?, final inner?) => '$outer && $inner',
        (final outer, final inner) => outer ?? inner,
      },
      trigger: _enclosingTrigger(node),
      opaque: opaque,
    );
  }

  /// The class [e] constructs, the constructor it names and the import
  /// prefix it was named through, or null when [e] builds nothing frx can
  /// name — a call's result, a value.
  ///
  /// Parse-only, so `SaveAction()` and `save()` are one shape, and a
  /// type-cased name is what tells a construction from a call: the convention
  /// Dart code keeps and frx already keys on. An import prefix is lower-case
  /// and stands in front of the class, `a.SaveAction()`; a static factory or a
  /// named constructor stands behind it, `GoAction.push()`. `const
  /// ResetAction()` is the one spelling the parser *knows* is a constructor.
  static _Construction? _constructionOf(Expression e) => switch (e) {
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
  /// type either way, and read as that the class of the first was `clear`.
  /// The case of the name in front tells them apart, as it does everywhere
  /// here: a class is type-cased and a prefix is not.
  static _Construction _created(ConstructorName c) {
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
  static bool _isTypeName(String name) =>
      DartNames.isTypeLike(name.replaceFirst(_leadingUnderscores, ''));

  static final _leadingUnderscores = RegExp('^_+');

  /// The nearest named argument between this dispatch and the callback root —
  /// `onChanged` for a dispatch inside `FieldVm(onChanged: …)`. Null when the
  /// dispatch sits directly in the view-model field's own callback.
  String? _enclosingTrigger(AstNode node) {
    for (var n = node.parent; n != null && n != _root; n = n.parent) {
      if (n is NamedArgument) {
        return n.name.lexeme;
      }
    }
    return null;
  }

  /// What a route constructor was handed, source-verbatim and without the
  /// `key:` auto_route adds to every generated route — `id: id`. Null when it
  /// takes nothing, so a plain route reads no differently than before.
  static String? _routeArgsOf(Expression e) {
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
  /// Off the tree, like the action a dispatch constructs. Read as text up to
  /// the first `(`, `next ?? const HomeRoute()` was a route type called
  /// `next ?? HomeRoute`, a `nextRoute` variable was the page `next`, and an
  /// import prefix stayed glued to the class — and casing any of them threw.
  /// A target that is not a construction is not a route frx can name; the
  /// hop is kept, with nowhere to point, and the graph says why.
  static String? _routeTypeOf(Expression e) => switch (_constructionOf(e)) {
    (:final className, constructor: _, prefix: _)
        when className.endsWith('Route') =>
      className,
    _ => null,
  };

  /// The condition of the nearest enclosing `if`, so a guarded dispatch can be
  /// drawn as an `alt` block. Stops at the callback boundary.
  static String? _enclosingCondition(AstNode node) {
    for (var n = node.parent; n != null; n = n.parent) {
      if (n is FunctionExpression) {
        return null; // left the callback
      }

      if (n is IfStatement) {
        return n.expression.toSource();
      }
    }
    return null;
  }
}
