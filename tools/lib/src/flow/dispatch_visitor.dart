/// Finding every `dispatch*(...)` in a subtree — and in the functions of the
/// same file it calls out to.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../ast/member_access.dart';
import 'dispatch_expression.dart';
import 'flow_model.dart';
import 'scope.dart';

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
/// and the unit root binds it — [boundNearby].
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
    if (body == null || boundNearby(name, at)) {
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
  /// left real actions on the orphan list — see [actionsIn].
  List<DispatchStep> _stepsFrom(MethodInvocation node, DispatchKind kind) {
    final arg = _actionArgumentOf(node);
    if (arg == null) {
      return [_stepFor(node, kind, null, null)];
    }
    return [
      for (final (e, condition) in actionsIn(arg, kind, null, {}))
        _stepFor(node, kind, e, condition),
    ];
  }

  DispatchStep _stepFor(
    MethodInvocation node,
    DispatchKind kind,
    Expression? arg,
    String? branch,
  ) {
    final built = arg == null ? null : constructionOf(arg);
    String? route;
    String? routeArgs;
    // A factory such as `GoAction.push(const LogInRoute())` says where it goes
    // in its first argument.
    if (arg is MethodInvocation && arg.target != null) {
      final inner = arg.argumentList.arguments
          .whereType<Expression>()
          .firstOrNull;
      if (inner != null) {
        route = routeTypeOf(inner);
        if (route != null) {
          routeArgs = routeArgsOf(inner);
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
        // Spelled off what it constructs rather than its source: `const
        // ResetAction()` is not the name of anything, and a prefix stands in
        // front of the class however the parser filed it.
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
