/// What a name standing in a parsed subtree is bound to from there: whether
/// something nearer shadows it, and what the local it names was built from.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Whether [name] is bound by something between [at] and the unit root.
///
/// Parameters, local variables, pattern variables, catch clauses, loop
/// variables — every binder Dart lets shadow a member with. Walking outwards
/// is enough because a binding that is not on this ancestor chain is not in
/// scope here, and a member the chain does not shadow is the one the name
/// means.
bool boundNearby(String name, AstNode at) {
  for (AstNode? n = at; n != null; n = n.parent) {
    if (_bindsIn(n, name)) {
      return true;
    }
  }
  return false;
}

bool _bindsIn(AstNode node, String name) {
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
bool _loopBinds(ForLoopParts parts, String name) {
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

bool _inParams(FormalParameterList? params, String name) =>
    params?.parameters.any((p) => p.name?.lexeme == name) ?? false;

/// Any variable a destructuring pattern introduces —
/// `for (final (i, t) in …)` binds both `i` and `t`.
bool _patternBinds(AstNode pattern, String name) {
  var found = false;
  pattern.accept(_PatternVariables((n) => found |= n == name));
  return found;
}

/// The initializer of the local [name] as seen from [at], or null when the
/// nearest binding of it is not a local with one.
Expression? localInitializer(String name, AstNode at) {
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
