import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:path/path.dart' as p;

import '../../ast/field_rename.dart';
import '../../ast/import_supply.dart' show declaredNamesIn;
import '../../ast/source_index.dart';
import '../../ast/workspace_uri.dart';
import '../../engine/changeset.dart';
import '../../model/page_artifact.dart';
import '../../model/substate_artifact.dart';
import '../../redux/app_state_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../util/generated_files.dart';
import '../../workspace/frx_workspace.dart';
import '../writing_command.dart';

/// A member a removal takes off a substate — a field of its state, a getter
/// of its facade — which the rest of the app reaches through the slot:
/// `logIn.tags`, `copyWith.logIn(tags: …)`.
typedef RemovedMember = ({SubstateArtifact owner, String name});

/// What one `remove` does, and what it takes away that its changes do not
/// show on their own.
///
/// A deleted file says what it declared, and an `AppState` edit which slot it
/// drops, so both are read off [plan]'s changes. A member spliced out of a
/// state class or the facade is not: the file is still there, one getter
/// shorter, and only the removal that spliced it knows which one.
class Removal {
  const Removal(this.plan, {this.members = const []});

  final WritePlan plan;
  final List<RemovedMember> members;
}

/// A file a removal leaves naming what it took away, and what it names.
typedef _Leftover = ({String path, List<String> names});

/// [removal]'s plan, narrating what it leaves in place after its own
/// narration.
///
/// Wrapped rather than asked of each kind, so a kind added later is covered
/// without remembering to be.
WritePlan withLeftovers(Removal removal, FrxWorkspace repo) {
  final plan = removal.plan;
  final leftovers = _leftoversOf(repo, plan.changes, removal.members);
  if (leftovers.isEmpty) {
    return plan;
  }
  return plan.copyWith(
    narrate: () {
      plan.narrate?.call();
      _narrate(leftovers);
    },
  );
}

/// What removing [changes]' files and [members] leaves behind: every other
/// source file that still imports one of the files, names a class one of them
/// declared, or reads a member or a slot that is gone.
///
/// **One question, asked the same way for every kind.** Each removal answered
/// "what still points at this" for itself or not at all: a field named the
/// reducers still assigning it, a selector the connectors still reading it,
/// and a substate, a page, a model, an action or a service said nothing — its
/// closing line sent you to `frx doctor`, which did not check. So
/// `remove theme --kind substate` left the persistor, a connector and the
/// tests importing a deleted state file; `remove task --kind model` a facade
/// field of that type; `remove forgot_password_action` the connector
/// dispatching it; `remove tasks --kind page` the `onTapTasks` hop `add-nav`
/// wrote into the home connector, pushing a route that no longer exists; and
/// the removal of a tab, the shell's `routes: [FeedRoute(), …]`. None of those
/// files is frx's to rewrite — they are somebody's code — but every one of
/// them is named here, at the moment of the decision, once.
///
/// What a deleted file declared is read off the file; a page connector also
/// takes its generated route type with it (`@RoutePage() FeedPageConnector` →
/// `FeedRoute`), since that is what the rest of the app names. A slot taken
/// off `AppState` is looked for the way `rename` finds it ([FieldRename]):
/// `app.dart` reads `theme.mode` through the facade and imports nothing of the
/// substate. A member is a whole token reached through its slot — see
/// [_reads] — so `isWaitingForType` is not a read of `isWaiting`, and a
/// widget's own `value` is not a read of a slice's.
///
/// The files the removal itself edits are judged on what they will say
/// afterwards.
List<_Leftover> _leftoversOf(
  FrxWorkspace repo,
  Changeset changes,
  List<RemovedMember> members,
) {
  final deleted = <String>{};
  final edited = <String, String>{};
  for (final change in changes.changes) {
    switch (change) {
      case DeleteFile(:final path):
        deleted.add(p.normalize(p.absolute(path)));
      case DeleteDirectory(:final path) when Directory(path).existsSync():
        for (final f in Directory(path).listSync(recursive: true)) {
          if (f is File) {
            deleted.add(p.normalize(p.absolute(f.path)));
          }
        }
      case EditFile(:final path, :final after):
        edited[p.normalize(p.absolute(path))] = after;
      default:
        break;
    }
  }

  final gone = <String>{};
  for (final path in deleted) {
    if (!path.endsWith('.dart') || isGenerated(path)) {
      continue;
    }
    final unit = sourceIndex.unitFor(File(path));
    gone.addAll(declaredNamesIn(unit));
    for (final c in unit.declarations.whereType<ClassDeclaration>()) {
      if (PageArtifact.isRoutePage(c)) {
        gone.add(_routeOf(c.namePart.typeName.lexeme));
      }
    }
  }
  final slots = _removedSlots(repo, edited);
  if (deleted.isEmpty && slots.isEmpty && members.isEmpty) {
    return const [];
  }

  final packages = repo.packageLibs();
  final found = <_Leftover>[];
  for (final package in FrxWorkspace.sourcePackages) {
    for (final tree in const ['lib', 'test']) {
      final dir = Directory(p.join(repo.root.path, package, tree));
      if (!dir.existsSync()) {
        continue;
      }
      for (final file in sourceIndex.filesUnder(dir)) {
        final path = p.normalize(file.absolute.path);
        if (deleted.contains(path) || isGenerated(path)) {
          continue;
        }
        final source = edited[path] ?? sourceIndex.sourceOf(file);
        final names = <String>{
          for (final (:uri, offset: _) in directivesIn(source))
            if (workspaceTarget(uri, from: path, packages: packages)
                case final target? when deleted.contains(target))
              p.basename(target),
          // Parsed only when the text says a name at all — most files do not.
          if (gone.any(source.contains) ||
              slots.any((s) => source.contains(s.from)) ||
              members.any((m) => source.contains(m.name)))
            ..._namesIn(source, gone: gone, slots: slots, members: members),
        };
        if (names.isNotEmpty) {
          found.add((path: path, names: names.toList()));
        }
      }
    }
  }
  return found..sort((a, b) => a.path.compareTo(b.path));
}

/// The `AppState` fields [edited] takes away, each as the [FieldRename] that
/// finds where the rest of the app reads it.
///
/// Judged on the text the removal will leave: a field whose `<Type> <field>`
/// parameter is no longer in it has gone.
List<FieldRename> _removedSlots(
  FrxWorkspace repo,
  Map<String, String> edited,
) {
  final AppStateSource source;
  try {
    source = AppStateSource.of(repo);
  } on Object {
    return const [];
  }
  final after = edited[p.normalize(source.file.absolute.path)];
  if (after == null) {
    return const [];
  }
  return [
    for (final s in source.readSubstates())
      if (s.isSubstate &&
          !RegExp(
            '\\b${RegExp.escape(s.type)}\\s+${RegExp.escape(s.field)}\\b',
          ).hasMatch(after))
        FieldRename(
          from: s.field,
          to: s.field,
          ownerTypes: {
            s.type,
            SubstateArtifact(Casing.parse(s.field)).selectorType,
          },
        ),
  ];
}

/// What [source] still says of what is removed: the classes among [gone] it
/// names without declaring them itself, and the [slots] and [members] it
/// reads, as `.field`.
Iterable<String> _namesIn(
  String source, {
  required Set<String> gone,
  required List<FieldRename> slots,
  required List<RemovedMember> members,
}) {
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  final own = declaredNamesIn(unit);
  final named = <String>{};
  final read = <String>{};
  for (var t = unit.beginToken; !t.isEof; t = t.next!) {
    if (t.type != TokenType.IDENTIFIER) {
      continue;
    }
    if (gone.contains(t.lexeme) && !own.contains(t.lexeme)) {
      named.add(t.lexeme);
    }
    for (final m in members) {
      if (t.lexeme == m.name && _reads(t, m.owner)) {
        read.add('.${m.name}');
      }
    }
  }
  return [
    ...named,
    ...read,
    for (final slot in slots)
      if (source.contains(slot.from) && slot.of(unit).isNotEmpty)
        '.${slot.from}',
  ];
}

/// Whether the member token [t] is reached through [owner]'s slot:
/// `logIn.tags` however the slot itself is reached, or a `tags:` handed to a
/// copy of the slice — `copyWith.logIn(…)`, `logIn.copyWith(…)`,
/// `LogInState(…)`.
///
/// The slot and not the bare word, because a member name is an ordinary one:
/// every slice `add-substate` makes has a `value`, and so does every
/// `ValueNotifier` and every `Switch(value: …)` in `ui`.
bool _reads(Token t, SubstateArtifact owner) {
  final before = t.previous!;
  if (before.lexeme == '.' || before.lexeme == '?.') {
    return before.previous?.lexeme == owner.field;
  }
  if (t.next?.lexeme != ':' || (before.lexeme != '(' && before.lexeme != ',')) {
    return false;
  }
  final callee = _openingParen(t)?.previous;
  return switch (callee?.lexeme) {
    null => false,
    'copyWith' =>
      callee!.previous?.lexeme == '.' &&
          callee.previous?.previous?.lexeme == owner.field,
    final name => name == owner.field || name == owner.stateType,
  };
}

/// The `(` of the argument list [label] is in, or null when the innermost
/// bracket around it is not one.
Token? _openingParen(Token label) {
  for (var t = label.previous!; t.type != TokenType.EOF; t = t.previous!) {
    if (t.endGroup case final end? when end.offset > label.end) {
      return t.lexeme == '(' ? t : null;
    }
  }
  return null;
}

/// The route auto_route generates for a `@RoutePage()` class, under the
/// router's `replaceInRouteName: 'PageConnector|Page,Route'`.
String _routeOf(String className) =>
    className.replaceFirst(RegExp(r'(PageConnector|Page)$'), 'Route');

/// Names each file a removal leaves importing what it deletes, naming what
/// that declared, or reading what it took off a substate — with what it
/// names.
///
/// Named in the preview, at the moment of the decision, rather than left to
/// "run the audit" in the closing line, which does not say which files. None
/// of them is rewritten: a reducer that assigns the field, a connector that
/// reads the getter, are somebody's to fix.
void _narrate(List<_Leftover> leftovers) {
  console.out.writeln(
    'Still names what is removed (left in place, will not compile):',
  );
  for (final l in leftovers) {
    console.out.writeln('  ! ${p.relative(l.path)} — ${l.names.join(', ')}');
  }
  console.out.writeln();
}
