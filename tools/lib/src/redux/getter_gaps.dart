/// Where a slice's fields and its getters on the facade disagree.
///
/// `add-field` writes the two together, and nothing kept them together after:
/// a field typed into the state file by hand compiles, passes the analyzer and
/// the audit, and is out of reach for every connector. The pair is the reason
/// the command exists, so the pair is what is compared here — not who edited
/// the file, or how.
library;

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../model/substate_artifact.dart';
import '../util/identifier_text.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';
import 'app_state_source.dart';

/// A field of a slice's state that nothing on the facade reads.
typedef FieldWithoutGetter = ({
  SubstateArtifact slice,
  File stateFile,
  String field,
  String type,
  int offset,
});

/// A member of the facade reading a field its slice's state does not have.
/// `owner` is null for a member of the mixin or of an extension, and `member`
/// for a read outside any member's body.
typedef GetterWithoutField = ({
  SubstateArtifact slice,
  File stateFile,
  String field,
  String? owner,
  String? member,
  int offset,
});

typedef GetterGaps = ({
  List<FieldWithoutGetter> fields,
  List<GetterWithoutField> getters,
});

/// Every disagreement between the state files and the facade of [repo], or —
/// with [stateFile] — those of that one slice.
///
/// Nothing for a project with no facade, and nothing about a file that does
/// not parse: a field missing from a recovered tree may be there in the text,
/// and the analyzer is already saying what is wrong with it.
GetterGaps getterGapsIn(FrxWorkspace repo, {String? stateFile}) {
  final fields = <FieldWithoutGetter>[];
  final getters = <GetterWithoutField>[];
  final gaps = (fields: fields, getters: getters);
  final facade = repo.selectorsFile;
  if (!facade.existsSync()) {
    return gaps;
  }

  final AppStateSource appState;
  try {
    appState = AppStateSource.of(repo);
  } on FrxRefusal {
    return gaps;
  }

  final slices = {
    for (final s in appState.readSubstates())
      if (s.isSubstate) s.field: SubstateArtifact.parse(s.field),
  };
  final unit = sourceIndex.unitFor(facade);
  if (_isBroken(facade)) {
    return gaps;
  }
  final reads = _FacadeReads(slices.keys.toSet(), _statesNamedIn(unit));
  unit.accept(reads);

  for (final MapEntry(key: name, value: slice) in slices.entries) {
    final file = slice.stateFile(appState.reduxDir);
    if (stateFile != null &&
        p.canonicalize(file.path) != p.canonicalize(stateFile)) {
      continue;
    }
    if (!file.existsSync()) {
      continue;
    }
    final state = classNamed(sourceIndex.unitFor(file), slice.stateType);
    final factory = state == null ? null : redirectingFactoryOf(state);
    if (state == null || factory == null || _isBroken(file)) {
      continue;
    }

    final declared = {
      for (final param in factory.parameters.parameters)
        ?param.name?.lexeme: param,
    };
    final read = reads.members[name] ?? const {};

    // A read of the slice whole hands every field on, and what becomes of them
    // is no longer on the facade to see.
    if (!reads.whole.contains(name)) {
      final reached = _reachedThrough(
        read.keys.where((n) => !declared.containsKey(n)),
        state,
      );
      final passedOn = reads.passed.contains(name)
          ? _readWhereTyped(slice.stateType, repo, except: file)
          : const <String>{};
      for (final MapEntry(key: field, value: param) in declared.entries) {
        if (!read.containsKey(field) &&
            !passedOn.contains(field) &&
            !reached.any((source) => mentionsIdentifier(source, field))) {
          fields.add((
            slice: slice,
            stateFile: file,
            field: field,
            type: param.type?.toSource() ?? 'Object?',
            offset: param.name!.offset,
          ));
        }
      }
    }

    for (final MapEntry(key: field, value: at) in read.entries) {
      if (declared.containsKey(field) ||
          _suppliedElsewhere(field, state, repo)) {
        continue;
      }
      final member = at.thisOrAncestorOfType<MethodDeclaration>();
      final owner = at.thisOrAncestorOfType<ExtensionTypeDeclaration>();
      getters.add((
        slice: slice,
        stateFile: file,
        field: field,
        owner: owner?.namePart.typeName.lexeme,
        member: member?.name.lexeme,
        offset: member?.name.offset ?? at.offset,
      ));
    }
  }
  return gaps;
}

bool _isBroken(File file) {
  final path = p.canonicalize(file.path);
  return sourceIndex.recovered.any((f) => p.canonicalize(f.path) == path);
}

/// What the members of [state] called one of [names] say: a facade getter over
/// `bool get hasToken => token != null;` is how `token` is read.
List<String> _reachedThrough(Iterable<String> names, ClassDeclaration state) {
  final wanted = names.toSet();
  final unit = state.root as CompilationUnit;
  return [
    for (final member in [
      ...state.body.members,
      for (final ext in unit.declarations.whereType<ExtensionDeclaration>())
        ...ext.body.members,
    ])
      if (member
          case MethodDeclaration(
            :final name,
          )
          when wanted.contains(name.lexeme))
        member.toSource(),
  ];
}

/// Whether something other than the factory gives [state] a member [name]: its
/// own body, a superclass or mixin frx does not read, freezed or `Object`, or
/// an extension anywhere the facade could import one from.
bool _suppliedElsewhere(
  String name,
  ClassDeclaration state,
  FrxWorkspace repo,
) {
  if (_onEveryState.contains(name) ||
      state.extendsClause != null ||
      state.implementsClause != null ||
      (state.withClause?.mixinTypes.any(
            (m) => !m.name.lexeme.startsWith(r'_$'),
          ) ??
          false)) {
    return true;
  }
  final own = state.body.members.any(
    (m) => switch (m) {
      MethodDeclaration() => m.name.lexeme == name,
      FieldDeclaration() => m.fields.variables.any(
        (v) => v.name.lexeme == name,
      ),
      _ => false,
    },
  );
  return own || _hasExtensionMember(name, repo);
}

const _onEveryState = {
  'copyWith',
  'toJson',
  'toString',
  'hashCode',
  'runtimeType',
  'noSuchMethod',
};

/// Asked only of a name nothing else explains, so the sweep is not paid by a
/// project whose wiring is whole. By name alone, whatever the extension is on:
/// this is what keeps the finding quiet, so it errs towards quiet.
bool _hasExtensionMember(String name, FrxWorkspace repo) {
  for (final file in sourceIndex.filesUnder(repo.businessLib)) {
    if (p.equals(file.path, repo.selectorsFile.path)) {
      continue;
    }
    final unit = sourceIndex.unitIf(
      file,
      (source) => source.contains('extension') && source.contains(name),
    );
    for (final ext
        in unit?.declarations.whereType<ExtensionDeclaration>() ??
            const <ExtensionDeclaration>[]) {
      if (ext.body.members.whereType<MethodDeclaration>().any(
        (m) => m.name.lexeme == name,
      )) {
        return true;
      }
    }
  }
  return false;
}

/// The names read off a [stateType] wherever `business` declares a parameter or
/// a variable of that type — what becomes of a slice the facade passes on:
/// `logRows(_state.console)` reads whatever `logRows` does.
///
/// By the names those have, file by file, without following the call: a name
/// typed so in one function and otherwise in the next counts as read in both,
/// which errs towards quiet.
Set<String> _readWhereTyped(
  String stateType,
  FrxWorkspace repo, {
  required File except,
}) {
  final found = <String>{};
  for (final file in sourceIndex.filesUnder(repo.businessLib)) {
    if (p.equals(file.path, except.path) ||
        p.equals(file.path, repo.selectorsFile.path)) {
      continue;
    }
    sourceIndex
        .unitIf(file, (source) => source.contains(stateType))
        ?.accept(_TypedReads(stateType, found));
  }
  return found;
}

class _TypedReads extends RecursiveAstVisitor<void> {
  _TypedReads(this._stateType, this._found);

  final String _stateType;
  final Set<String> _found;
  final _names = <String>{};

  @override
  void visitCompilationUnit(CompilationUnit node) {
    final typed = _Typed(_stateType);
    node.accept(typed);
    _names.addAll(typed.names);
    super.visitCompilationUnit(node);
  }

  @override
  void visitExtensionDeclaration(ExtensionDeclaration node) {
    if (node.onClause?.extendedType.toSource() == _stateType) {
      node.accept(_Identifiers(_found));
    }
    super.visitExtensionDeclaration(node);
  }

  @override
  void visitObjectPattern(ObjectPattern node) {
    if (node.type.toSource() == _stateType) {
      _found.addAll([for (final field in node.fields) ?field.effectiveName]);
    }
    super.visitObjectPattern(node);
  }

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (_names.contains(node.prefix.name)) {
      _found.add(node.identifier.name);
    }
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    if (node.target
        case SimpleIdentifier(
          :final name,
        )
        when _names.contains(name)) {
      _found.add(node.propertyName.name);
    }
    super.visitPropertyAccess(node);
  }
}

/// The parameters and variables of a file declared to be a `_type`.
class _Typed extends RecursiveAstVisitor<void> {
  _Typed(this._type);

  final String _type;
  final names = <String>{};

  bool _matches(TypeAnnotation? type) =>
      type is NamedType && type.name.lexeme == _type;

  @override
  void visitRegularFormalParameter(RegularFormalParameter node) {
    if (_matches(node.type)) {
      names.addAll([?node.name?.lexeme]);
    }
    super.visitRegularFormalParameter(node);
  }

  @override
  void visitVariableDeclarationList(VariableDeclarationList node) {
    if (_matches(node.type)) {
      names.addAll([for (final v in node.variables) v.name.lexeme]);
    }
    super.visitVariableDeclarationList(node);
  }
}

class _Identifiers extends RecursiveAstVisitor<void> {
  _Identifiers(this._found);

  final Set<String> _found;

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) => _found.add(node.name);
}

/// What the facade calls an `AppState`: `state` on the mixin, and whatever each
/// `extension type Select…(AppState _state)` named its own.
Set<String> _statesNamedIn(CompilationUnit unit) => {
  'state',
  for (final ext in unit.declarations.whereType<ExtensionTypeDeclaration>())
    ?_appStateParameter.firstMatch(ext.namePart.toSource())?.group(1),
};

final _appStateParameter = RegExp(r'\bAppState\s+(\w+)');

/// What a facade reads off each slice.
class _FacadeReads extends RecursiveAstVisitor<void> {
  _FacadeReads(this._slices, this._states);

  final Set<String> _slices;
  final Set<String> _states;

  /// slice → the member read off it → where, the first time.
  final members = <String, Map<String, AstNode>>{};

  /// Slices handed whole to a function, whose reads are its own.
  final passed = <String>{};

  /// Slices read whole any other way: returned, held in a local.
  final whole = <String>{};

  @override
  void visitPrefixedIdentifier(PrefixedIdentifier node) {
    if (_states.contains(node.prefix.name)) {
      _slice(node.identifier.name, node);
    }
    super.visitPrefixedIdentifier(node);
  }

  @override
  void visitPropertyAccess(PropertyAccess node) {
    final onState = switch (node.target) {
      SimpleIdentifier(:final name) => _states.contains(name),
      PropertyAccess(target: ThisExpression(), :final propertyName) =>
        _states.contains(propertyName.name),
      _ => false,
    };
    if (onState) {
      _slice(node.propertyName.name, node);
    }
    super.visitPropertyAccess(node);
  }

  void _slice(String name, Expression read) {
    if (!_slices.contains(name)) {
      return;
    }
    final member = switch (read.parent) {
      PropertyAccess(:final target, :final propertyName)
          when identical(target, read) =>
        propertyName,
      MethodInvocation(:final target, :final methodName)
          when identical(target, read) =>
        methodName,
      _ => null,
    };
    if (member == null) {
      final given = read.parent is ArgumentList || read.parent is NamedArgument;
      (given ? passed : whole).add(name);
    } else {
      (members[name] ??= {}).putIfAbsent(member.name, () => member);
    }
  }
}
