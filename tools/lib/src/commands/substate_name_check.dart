/// Which names a substate cannot take: the ones its getter would collide with,
/// and the folders, fields and classes that belong to something else.
library;

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/import_supply.dart' show declaredNamesIn;
import '../ast/source_index.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../scaffold/artifact_templates.dart';
import '../util/dart_names.dart';
import '../util/generated_files.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';

/// The names a new substate in [repo] cannot take, each with what owns it.
Map<String, String> substateNamesTaken(FrxWorkspace repo) => {
  ..._taken,
  ..._actionMembersIn(repo),
};

/// What a substate's field sits beside: the members freezed gives
/// `AppState`, the facade's own `state` getter its getter would join, and
/// every member of the classes that facade is mixed into.
final Map<String, String> _taken = {
  ...DartNames.freezedMembers,
  for (final member in DartNames.reduxActionMembers)
    member: "async_redux's `ReduxAction.$member`, which every action has",
  for (final member in DartNames.vmFactoryMembers)
    member: "async_redux's `VmFactory.$member`, which every connector has",
  ArtifactTemplates.setterPayload:
      'the payload every setter action takes '
      '(`Set…Action.${ArtifactTemplates.setterPayload}`)',
  'state': "the Selectors mixin's `state` getter",
};

/// Refuses a name whose folder, field or classes already belong to
/// something that is not this substate.
///
/// Three ways to collide:
///
/// * the **folder** is one of `redux/`'s shared ones (`common`, `models`,
///   `services`) — the infrastructure every action and service imports;
/// * the **field** is on `AppState` already and is not a substate —
///   `add-substate wait` would write a `SelectWait` over async_redux's `Wait`;
/// * a **class** it generates is declared by the Redux layer already —
///   `add-substate app` would write a second `AppState`.
void refuseForeign(
  FrxWorkspace repo,
  AppStateSource source,
  SubstateArtifact a,
) {
  if (!FrxWorkspace.isSubstateDir(a.folder)) {
    throw FrxRefusal(
      "redux/${a.folder}/ is the Redux layer's shared folder, not a "
      'substate. Pick another name.',
    );
  }

  var wired = false;
  for (final existing in source.readSubstates()) {
    if (existing.field != a.field) {
      continue;
    }
    if (existing.type != a.stateType) {
      throw FrxRefusal(
        'AppState already has a field "${a.field}" '
        '(${existing.type}), which is not this substate. Pick another name.',
      );
    }
    wired = true;
  }

  final generated = {
    a.stateType,
    // The facade holds every substate's selector type, so a substate being
    // scaffolded again finds its own there.
    if (!wired) a.selectorType,
    a.actionClass,
    a.addActionClass,
    a.retrieveActionClass,
  };
  for (final (:file, :names) in _sharedDeclarations(source.reduxDir)) {
    final clash = names.intersection(generated);
    if (clash.isNotEmpty) {
      throw FrxRefusal(
        '${clash.first} is declared in ${p.relative(file.path)} already; a '
        'substate named "${a.folder}" would declare it again. Pick another '
        'name.',
      );
    }
  }
}

/// Every public member an action under `redux/` declares, each with the
/// class that declares it: a payload field, a getter, a method, the base
/// `Action`'s `deps` and `env`.
///
/// The project's own half of what [DartNames.reduxActionMembers] lists for the
/// package: the template's `SetLanguageAction` takes a `locale`, and a
/// `locale` slice's getter would be overridden by it. An action is a class
/// extending a `…Action`, or a mixin on one.
Map<String, String> _actionMembersIn(FrxWorkspace repo) {
  final reduxDir = repo.businessRedux;
  if (!reduxDir.existsSync()) {
    return const {};
  }
  final taken = <String, String>{};
  for (final file in sourceIndex.filesUnder(reduxDir)) {
    for (final declaration in sourceIndex.unitFor(file).declarations) {
      final (owner, members) = switch (declaration) {
        ClassDeclaration(:final namePart, :final extendsClause, :final body)
            when extendsClause?.superclass.name.lexeme.endsWith('Action') ??
                false =>
          (namePart.typeName.lexeme, body.members),
        MixinDeclaration(:final name, :final onClause, :final body)
            when onClause?.superclassConstraints.any(
                  (t) => t.name.lexeme.endsWith('Action'),
                ) ??
                false =>
          (name.lexeme, body.members),
        _ => (null, const <ClassMember>[]),
      };
      for (final member in _memberNames(members)) {
        taken.putIfAbsent(
          member,
          () =>
              '`$owner.$member` (${repo.rel(file.path)}), which the '
              "slice's getter on Selectors would collide with",
        );
      }
    }
  }
  return taken;
}

/// The public names [members] declare.
Iterable<String> _memberNames(List<ClassMember> members) sync* {
  for (final member in members) {
    final names = switch (member) {
      FieldDeclaration(:final fields) => [
        for (final v in fields.variables) v.name.lexeme,
      ],
      MethodDeclaration(:final name) => [name.lexeme],
      _ => const <String>[],
    };
    yield* names.where((n) => !n.startsWith('_'));
  }
}

/// The names the Redux layer declares outside any substate: `AppState`,
/// `Selectors`, the store's helpers, the shared `common/` and `models/`.
Iterable<({File file, Set<String> names})> _sharedDeclarations(
  Directory reduxDir,
) sync* {
  if (!reduxDir.existsSync()) {
    return;
  }
  for (final entry in reduxDir.listSync()) {
    final base = p.basename(entry.path);
    final files = switch (entry) {
      File() when base.endsWith('.dart') => [entry],
      Directory() when !FrxWorkspace.isSubstateDir(base) =>
        entry.listSync(recursive: true).whereType<File>(),
      _ => const <File>[],
    };
    for (final file in files) {
      if (file.path.endsWith('.dart') && !isGenerated(file.path)) {
        yield (
          file: file,
          names: declaredNamesIn(sourceIndex.unitFor(file)),
        );
      }
    }
  }
}
