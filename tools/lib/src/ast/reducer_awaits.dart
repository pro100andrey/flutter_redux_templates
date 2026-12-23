/// Async reducers that hand back a state older than the store's.
///
/// async_redux applies what an async reducer returns in the microtask its
/// future completes in, and only if the reducer awaited something on the way.
/// One that returns with no `await` behind it returns a future already
/// complete, whose listener Dart calls a microtask later: the state it built
/// when it was dispatched lands over whatever another action wrote in between.
/// Nothing fails; a write is quietly put back. The library says so
/// (`assertUncompletedFuture`) and leaves making sure to the author.
///
/// `state.copyWith(x: await …)` is the same loss one step further in: `state`
/// is read before the `await`, so what lands during it is put back too.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// One place a reducer returns a stale state: which method, where, and whether
/// the cause is an `await` inside the very expression that reads `state`.
typedef StaleReturn = ({String owner, String method, int offset, bool inside});

/// The stale returns of every async method of [unit] that builds the state —
/// `reduce()`, and those beside it declared to return a future of it.
///
/// By control flow, with an `await` counted only where every path runs it, and
/// only of a returned value that is a state on sight: `state`, a `copyWith` of
/// it, a local holding one, or a call of a synchronous method beside it. What
/// some other call returns takes types to know, and may be a future, which a
/// `return` awaits.
List<StaleReturn> staleReturnsIn(
  CompilationUnit unit, {
  String stateType = 'AppState',
}) {
  final out = <StaleReturn>[];
  for (final cls in unit.declarations.whereType<ClassDeclaration>()) {
    final methods = cls.body.members.whereType<MethodDeclaration>().toList();
    final builders = {
      for (final m in methods)
        if (!m.body.isAsynchronous && _isState(m.returnType, stateType))
          m.name.lexeme,
    };
    for (final method in methods) {
      if (!method.body.isAsynchronous ||
          method.body.isGenerator ||
          !_isFutureState(method.returnType, stateType)) {
        continue;
      }
      _Walk(
        builders: builders,
        onStale: (at, {required inside}) => out.add((
          owner: cls.namePart.typeName.lexeme,
          method: method.name.lexeme,
          offset: at.offset,
          inside: inside,
        )),
      ).body(method.body);
    }
  }
  return out;
}

String _typeText(TypeAnnotation? type) => type?.toSource() ?? '';

bool _isState(TypeAnnotation? type, String state) =>
    const {'', '?'}.any((q) => _typeText(type) == '$state$q');

bool _isFutureState(TypeAnnotation? type, String state) =>
    const {
      '',
      '?',
    }.any(
      (q) =>
          {'Future<$state$q>', 'FutureOr<$state$q>'}.contains(_typeText(type)),
    );

/// Walks a body in the order it runs, carrying whether an `await` is behind.
///
/// Each step answers what holds after it: whether an `await` has run on every
/// path that gets there, or null when none does — it returned or threw.
class _Walk {
  _Walk({required this.builders, required this.onStale});

  /// The synchronous methods of the class that return a state.
  final Set<String> builders;

  final void Function(AstNode at, {required bool inside}) onStale;

  /// Locals holding a state built in this body.
  final _held = <String>{};

  void body(FunctionBody body) {
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        _returned(expression, awaited: false);
      case BlockFunctionBody(:final block):
        _all(block.statements, awaited: false);
      default:
        break;
    }
  }

  bool? _all(List<Statement> statements, {required bool awaited}) {
    bool? now = awaited;
    for (final statement in statements) {
      if (now == null) {
        return null;
      }
      now = _step(statement, awaited: now);
    }
    return now;
  }

  bool? _step(Statement statement, {required bool awaited}) {
    switch (statement) {
      case Block(:final statements):
        return _all(statements, awaited: awaited);
      case ReturnStatement(:final expression):
        if (expression != null) {
          _returned(expression, awaited: awaited);
        }
        return null;
      case ExpressionStatement(:final expression):
        return expression is ThrowExpression || expression is RethrowExpression
            ? null
            : awaited || _awaits(expression);
      case VariableDeclarationStatement(:final variables):
        var now = awaited;
        for (final variable in variables.variables) {
          final value = variable.initializer;
          if (value == null) {
            continue;
          }
          if (_buildsState(value)) {
            _held.add(variable.name.lexeme);
          }
          now = now || _awaits(value);
        }
        return now;
      case PatternVariableDeclarationStatement(:final declaration):
        return awaited || _awaits(declaration.expression);
      case IfStatement():
        final now = awaited || _awaits(statement.expression);
        final otherwise = statement.elseStatement;
        return _join([
          _step(statement.thenStatement, awaited: now),
          if (otherwise == null) now else _step(otherwise, awaited: now),
        ]);
      case SwitchStatement(:final expression, :final members):
        final now = awaited || _awaits(expression);
        // Whether the cases cover every value takes types to know, so without
        // a default the way past all of them stays open.
        return _join([
          for (final m in members) _all(m.statements, awaited: now),
          if (!members.any((m) => m is SwitchDefault)) now,
        ]);
      case TryStatement(:final body, :final catchClauses, :final finallyBlock):
        final before = _join([
          _step(body, awaited: awaited),
          // A catch can run before anything in the body has.
          for (final clause in catchClauses)
            _step(clause.body, awaited: awaited),
        ]);
        if (finallyBlock == null) {
          return before;
        }
        final last = _step(finallyBlock, awaited: awaited);
        return before == null || last == null ? null : before || last;
      case ForStatement(:final forLoopParts, :final body, :final awaitKeyword):
        final now = awaited || _headAwaits(forLoopParts);
        // The body may run no times; an `await for` waits for its stream even
        // when that yields nothing.
        _step(body, awaited: now || awaitKeyword != null);
        return now || awaitKeyword != null;
      case WhileStatement(:final condition, :final body):
        final now = awaited || _awaits(condition);
        _step(body, awaited: now);
        return now;
      case DoStatement(:final body, :final condition):
        return (_step(body, awaited: awaited) ?? awaited) || _awaits(condition);
      case LabeledStatement(:final statement):
        return _step(statement, awaited: awaited);
      default:
        return awaited;
    }
  }

  static bool _headAwaits(ForLoopParts parts) => switch (parts) {
    ForEachParts(:final iterable) => _awaits(iterable),
    ForPartsWithDeclarations(:final variables) => variables.variables.any(
      (v) => v.initializer != null && _awaits(v.initializer!),
    ),
    ForPartsWithExpression(:final initialization?) => _awaits(initialization),
    _ => false,
  };

  void _returned(Expression value, {required bool awaited}) {
    switch (value) {
      case ParenthesizedExpression(:final expression):
        _returned(expression, awaited: awaited);
      case ConditionalExpression():
        final now = awaited || _awaits(value.condition);
        _returned(value.thenExpression, awaited: now);
        _returned(value.elseExpression, awaited: now);
      case SwitchExpression(:final expression, :final cases):
        final now = awaited || _awaits(expression);
        for (final c in cases) {
          _returned(c.expression, awaited: now);
        }
      default:
        if (!_buildsState(value)) {
          return;
        }
        if (_hasAwait(value)) {
          onStale(value, inside: true);
        } else if (!awaited) {
          onStale(value, inside: false);
        }
    }
  }

  /// Whether [value] is, on sight, a state of the store's.
  bool _buildsState(Expression value) => switch (value) {
    ParenthesizedExpression(:final expression) => _buildsState(expression),
    SimpleIdentifier(:final name) => name == 'state' || _held.contains(name),
    MethodInvocation(target: null, :final methodName) => builders.contains(
      methodName.name,
    ),
    // `state.copyWith(…)`, `state.copyWith.login(…)`, `state.copyWith.a.b(…)`.
    MethodInvocation(:final target?, :final methodName) =>
      methodName.name == 'copyWith'
          ? _buildsState(target)
          : _isCopyWith(target),
    _ => false,
  };

  bool _isCopyWith(Expression target) => switch (target) {
    PrefixedIdentifier(:final prefix, :final identifier) =>
      identifier.name == 'copyWith' && _buildsState(prefix),
    PropertyAccess(:final target?, :final propertyName) =>
      (propertyName.name == 'copyWith' && _buildsState(target)) ||
          _isCopyWith(target),
    _ => false,
  };
}

/// What holds where several ways meet: null where none arrives, and awaited
/// only where each that does has awaited.
bool? _join(List<bool?> ways) {
  final arriving = ways.nonNulls;
  return arriving.isEmpty ? null : arriving.every((awaited) => awaited);
}

/// Whether evaluating [expression] runs an `await`, whichever way it goes.
bool _awaits(Expression expression) {
  final finder = _Awaits(everyWay: true);
  expression.accept(finder);
  return finder.found;
}

/// Whether there is an `await` in [expression] at all, closures aside.
bool _hasAwait(Expression expression) {
  final finder = _Awaits(everyWay: false);
  expression.accept(finder);
  return finder.found;
}

class _Awaits extends RecursiveAstVisitor<void> {
  _Awaits({required this.everyWay});

  /// Count only what runs on every evaluation, not one branch's `await`.
  final bool everyWay;

  var found = false;

  @override
  void visitAwaitExpression(AwaitExpression node) => found = true;

  /// A closure's `await` is the closure's.
  @override
  void visitFunctionExpression(FunctionExpression node) {}

  @override
  void visitConditionalExpression(ConditionalExpression node) => everyWay
      ? node.condition.accept(this)
      : super.visitConditionalExpression(node);

  @override
  void visitBinaryExpression(BinaryExpression node) =>
      everyWay && const {'??', '&&', '||'}.contains(node.operator.lexeme)
      ? node.leftOperand.accept(this)
      : super.visitBinaryExpression(node);

  @override
  void visitSwitchExpression(SwitchExpression node) => everyWay
      ? node.expression.accept(this)
      : super.visitSwitchExpression(node);

  @override
  void visitIfElement(IfElement node) =>
      everyWay ? node.expression.accept(this) : super.visitIfElement(node);

  @override
  void visitForElement(ForElement node) {
    if (!everyWay) {
      super.visitForElement(node);
    }
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    node.target?.accept(this);
    if (!everyWay || !node.isNullAware) {
      node.argumentList.accept(this);
    }
  }
}
