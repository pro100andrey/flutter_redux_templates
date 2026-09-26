import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:path/path.dart' as p;

import '../../ast/declarations.dart';
import '../../ast/field_rename.dart';
import '../../ast/import_supply.dart' show declaredNamesIn;
import '../../ast/source_index.dart';
import '../../ast/workspace_uri.dart';
import '../../engine/changeset.dart';
import '../../model/naming_convention.dart';
import '../../model/page_artifact.dart';
import '../../model/substate_artifact.dart';
import '../../redux/app_state_source.dart';
import '../../redux/selector_accessors.dart';
import '../../redux/selectors_source.dart';
import '../../util/console.dart';
import '../../util/generated_files.dart';
import '../../workspace/frx_workspace.dart';
import '../writing_command.dart';

/// A member a removal takes off a substate, which the rest of the app reaches
/// through the slot: `logIn.tags`, `SelectLogIn(state).tags`.
class RemovedMember {
  /// A field of [owner]'s state class — read through the slot, and written
  /// too: `copyWith.logIn(tags: …)`, `logIn.copyWith(tags: …)`,
  /// `LogInState(tags: …)`.
  const RemovedMember.field(this.owner, this.name) : isField = true;

  /// A getter or accessor of [owner]'s facade, which is only ever read. A
  /// `tags:` handed to a copy of the slice writes the state's field, which a
  /// selector's removal leaves where it is.
  const RemovedMember.getter(this.owner, this.name) : isField = false;

  final SubstateArtifact owner;
  final String name;
  final bool isField;
}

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

/// The accessors [owner]'s facade derives from its getter [getter] — a
/// table's `byId`, indexing `table` — as members a reader of them reads.
///
/// A removal of the getter takes them with it (`SelectorsSource` does), so a
/// connector calling `tasks.byId(id)` stops compiling as surely as one reading
/// `tasks.table`, and was never named.
List<RemovedMember> derivedAccessorsGoing(
  SelectorsSource selectors,
  SubstateArtifact owner,
  String getter,
) {
  if (!selectors.exists) {
    return const [];
  }
  final ext = extensionTypeNamed(selectors.unit, owner.selectorType);
  return [
    if (ext != null)
      for (final m in derivedAccessorsOf(ext, getter))
        RemovedMember.getter(owner, m.name.lexeme),
  ];
}

/// A file a removal leaves naming what it took away, and what it names.
typedef _Leftover = ({String path, List<String> names});

/// [removal]'s plan, narrating what it leaves in place after its own
/// narration.
///
/// Wrapped rather than asked of each kind, so a kind added later is covered
/// without remembering to be.
///
/// Swept when the narration runs and not before: only the human preview
/// prints it, and a `--json` run — the editor's preview and its apply — paid
/// for a sweep of the whole project to throw it away. Its own snapshot of the
/// sources, since the plan's has closed by then; nothing has been applied, so
/// it reads what the plan read.
WritePlan withLeftovers(Removal removal, FrxWorkspace repo) {
  final plan = removal.plan;
  return plan.copyWith(
    narrate: () {
      plan.narrate?.call();
      final leftovers = inSourceIndex(
        () => _leftoversOf(repo, plan.changes, removal.members),
      );
      if (leftovers.isNotEmpty) {
        _narrate(leftovers);
      }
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
/// `FeedRoute`), since that is what the rest of the app names. A file that
/// spells one of those names but imports its own class of that name is not
/// naming the deleted one — see [_Sweep.namesIn]. A slot taken off `AppState`
/// is looked for the way `rename` finds it ([FieldRename]): `app.dart` reads
/// `theme.mode` through the facade and imports nothing of the substate. A
/// member is a whole token reached through its slot — see [_reads] — so
/// `isWaitingForType` is not a read of `isWaiting`, and a widget's own `value`
/// is not a read of a slice's; inside the slice's own actions, where a reducer
/// reaches the slice through a local, a field is looked for as a word.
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

  // The slice's own actions, for each field taken off it: a reducer there
  // reaches the slice through a local (`final s = state.logIn;`) or a
  // parameter as often as through the slot, and a local is exactly what a
  // token rule cannot follow. Scoped to the folder, a word is precise enough.
  final ownActions = <String, List<RemovedMember>>{};
  for (final m in members) {
    if (m.isField) {
      (ownActions[p.normalize(m.owner.actionsDir(repo.businessRedux).path)] ??=
              [])
          .add(m);
    }
  }

  final sweep = _Sweep(
    deleted: deleted,
    gone: gone,
    slots: slots,
    members: members,
    packages: repo.packageLibs(),
  );
  final found = <_Leftover>[];
  for (final file in repo.sourceFiles()) {
    final path = p.normalize(file.absolute.path);
    if (deleted.contains(path)) {
      continue;
    }
    final source = edited[path] ?? sourceIndex.sourceOf(file);
    final targets = [
      for (final (:uri, offset: _) in directivesIn(source))
        ?workspaceTarget(uri, from: path, packages: sweep.packages),
    ];
    final names = <String>{
      for (final target in targets)
        if (deleted.contains(target)) p.basename(target),
      if (sweep.mayName(source))
        ...sweep.namesIn(
          source,
          // The index's tree when the file is as it is on disk; a file the
          // removal edits is judged on its new text, which nothing has parsed.
          unit: edited.containsKey(path)
              ? parseText(source)
              : sourceIndex.unitFor(file),
          targets: targets,
        ),
      for (final MapEntry(key: dir, value: fields) in ownActions.entries)
        if (p.isWithin(dir, path))
          for (final m in fields)
            if (RegExp('\\b${RegExp.escape(m.name)}\\b').hasMatch(source))
              '.${m.name}',
    };
    if (names.isNotEmpty) {
      found.add((path: path, names: names.toList()));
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
        SubstateArtifact.parse(s.field).slot(),
  ];
}

/// What one leftover sweep looks for, and what it has learnt about the files
/// the swept ones import.
class _Sweep {
  _Sweep({
    required this.deleted,
    required this.gone,
    required this.slots,
    required this.members,
    required this.packages,
  });

  final Set<String> deleted;
  final Set<String> gone;
  final List<FieldRename> slots;
  final List<RemovedMember> members;
  final Map<String, String> packages;

  /// What each imported file declares, read once however many files import
  /// it — `app_state.dart` is imported by most of them.
  final _declared = <String, Set<String>>{};

  /// Whether [source] can name anything removed, judged on its text so that
  /// most files are never parsed.
  ///
  /// A member counts only beside its owner: a read goes through the slot, the
  /// facade type or the state type, so a file that says `value` and none of
  /// the three — most of `ui` — cannot read a slice's `value`.
  bool mayName(String source) =>
      gone.any(source.contains) ||
      slots.any((s) => source.contains(s.from)) ||
      members.any(
        (m) =>
            source.contains(m.name) &&
            (source.contains(m.owner.field) ||
                source.contains(m.owner.selectorType) ||
                source.contains(m.owner.stateType)),
      );

  /// What [source] still says of what is removed: the classes among [gone] it
  /// names without declaring or importing a class of that name of its own,
  /// and the [slots] and [members] it reads, as `.field`.
  ///
  /// A name is the deleted class only when nothing else in reach declares it.
  /// `SetEmailAction` is an action of `forgot_password` and of `log_in`
  /// alike, and the log-in connectors, importing their own, were listed as
  /// "will not compile" when the other one went.
  Iterable<String> namesIn(
    String source, {
    required CompilationUnit unit,
    required List<String> targets,
  }) {
    final own = declaredNamesIn(unit);
    final named = <String>{};
    final read = <String>{};
    for (var t = unit.beginToken; !t.isEof; t = t.next!) {
      // Pseudo-keywords too: a field called `source`, `on` or `when` is an
      // identifier to everything but the scanner.
      if (!t.isIdentifier) {
        continue;
      }
      if (gone.contains(t.lexeme) &&
          !own.contains(t.lexeme) &&
          !_importedElsewhere(t.lexeme, targets)) {
        named.add(t.lexeme);
      }
      for (final m in members) {
        if (t.lexeme == m.name && _reads(t, m)) {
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

  /// Whether one of [targets] — the files a file imports — that survives the
  /// removal declares [name] itself.
  bool _importedElsewhere(String name, List<String> targets) {
    for (final target in targets) {
      if (deleted.contains(target) || !target.endsWith('.dart')) {
        continue;
      }
      final declared = _declared.putIfAbsent(target, () {
        final file = File(target);
        return file.existsSync()
            ? declaredNamesIn(sourceIndex.unitFor(file))
            : const {};
      });
      if (declared.contains(name)) {
        return true;
      }
    }
    return false;
  }
}

/// Whether the member token [t] is a read or a write of [m]: `logIn.tags`
/// however the slot itself is reached, `SelectLogIn(state).tags` through a
/// facade built on the spot, and — for a field — a `tags:` handed to a copy
/// of the slice: `copyWith.logIn(…)`, `logIn.copyWith(…)`, `LogInState(…)`.
///
/// The slot and not the bare word, because a member name is an ordinary one:
/// every slice `add-substate` makes has a `value`, and so does every
/// `ValueNotifier` and every `Switch(value: …)` in `ui`. And a call that is
/// merely *named* like the slot is not a copy of it — `authApi.logIn(email:
/// …)` hands an API its argument.
bool _reads(Token t, RemovedMember m) {
  final owner = m.owner;
  final before = t.previous!;
  if (before.lexeme == '.' || before.lexeme == '?.') {
    final target = before.previous;
    if (target?.lexeme == owner.field) {
      return true;
    }
    if (target?.lexeme != ')') {
      return false;
    }
    final built = _openerOf(target!)?.previous?.lexeme;
    return built == owner.selectorType ||
        (m.isField && built == owner.stateType);
  }
  if (!m.isField ||
      t.next?.lexeme != ':' ||
      (before.lexeme != '(' && before.lexeme != ',')) {
    return false;
  }
  final callee = _openingParen(t)?.previous;
  if (callee == null) {
    return false;
  }
  final dot = callee.previous?.lexeme == '.' ? callee.previous : null;
  final receiver = dot?.previous?.lexeme;
  final name = callee.lexeme;
  return (name == 'copyWith' && receiver == owner.field) ||
      (name == owner.field && receiver == 'copyWith') ||
      name == owner.stateType ||
      receiver == owner.stateType;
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

/// The bracket [close] closes, or null when there is none before it.
Token? _openerOf(Token close) {
  for (var t = close.previous!; t.type != TokenType.EOF; t = t.previous!) {
    if (identical(t.endGroup, close)) {
      return t;
    }
  }
  return null;
}

/// The route auto_route generates for a `@RoutePage()` class, under the
/// router's `replaceInRouteName: 'PageConnector|Page,Route'`: the page's base
/// as [NamingConvention] reads it off the class, and `Route`. A class that
/// ends in neither is its own route name.
String _routeOf(String className) {
  final (:base, :suffix, kind: _, prefix: _) = NamingConvention.candidatesFor(
    className,
  ).first;
  return suffix == 'PageConnector' || suffix == 'Page'
      ? '${base}Route'
      : className;
}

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
