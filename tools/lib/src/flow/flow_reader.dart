import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../ast/workspace_uri.dart';
import '../redux/app_state_source.dart';
import '../util/refusal.dart';
import '../util/text_search.dart';
import '../workspace/frx_workspace.dart';
import 'action_index.dart';
import 'action_reader.dart';
import 'connector_visitor.dart';
import 'dispatch_visitor.dart';
import 'flow_model.dart';

/// Every `dispatch*(...)` in a file, the offsets of their call sites, and the
/// action files the file's imports resolve to.
typedef DispatchRead = ({
  List<DispatchStep> steps,
  Set<int> callSites,
  Map<String, File> actionFiles,
});

/// Reads a page's use-case flow out of the source AST.
///
/// Parse-only, like the rest of frx — which means the parser cannot know that
/// `RegistrationAction(...)` is a constructor rather than a function call, so
/// both arrive as a [MethodInvocation] with a null target. That's fine: frx
/// already keys off the naming conventions it generates.
class FlowReader {
  /// [composed] is the substates `AppState` composes, for a caller that has
  /// read them already; left out, the reader asks `AppState` itself.
  FlowReader(this.workspace, {Set<String>? composed})
    : _givenComposed = composed;

  final FrxWorkspace workspace;

  /// Build the flow for [connectorFile] — its `_Vm` callbacks, the actions they
  /// dispatch, and what each of those actions does.
  /// **It descends into the connectors the page is composed of.** A route
  /// connector need not hold a view-model at all: a page split into regions
  /// hands each slot a connector of its own, and the frame is then a `build`
  /// that constructs six widgets and reads nothing. Stopping at the route
  /// connector reported such a page as having no interactions — not "the frame
  /// has none", which is true, but "the page has none", which is the opposite
  /// of why the split was made. The regions are where every callback went.
  ///
  /// Depth is not bounded. The composition that prompted this is three deep —
  /// a page, a content region switching between eight views, and a rail taking
  /// a project picker as a slot — and "one level" would be a number chosen to
  /// fit one app.
  ///
  /// One index scope per read: the walk reaches an action file through the
  /// region that dispatches it and again through the page's own imports, and
  /// outside a scope every lookup is a fresh parse.
  PageFlow read({
    required File connectorFile,
    required String page,
    required String connectorClass,
    required String pageClass,
  }) => inSourceIndex(
    () => _read(
      connectorFile: connectorFile,
      page: page,
      connectorClass: connectorClass,
      pageClass: pageClass,
    ),
  );

  PageFlow _read({
    required File connectorFile,
    required String page,
    required String connectorClass,
    required String pageClass,
  }) {
    final useCases = <UseCase>[];
    final actions = <String, ActionInfo>{};
    final regionFiles = <String, String>{};
    final untraced = <UntracedDispatch>[];

    // Each spelling once per file that dispatches it: one file's imports
    // give one spelling one meaning, and two files' need not.
    final resolved = <(String?, String)>{};
    final keys = <(String?, String), String>{};

    // An action reached by name from one region and through an import from
    // another is read: the import settles it, whichever came first.
    final byName = <String>{};
    final read = <String>{};

    // Keyed by canonical path: a region reachable through two slots is one
    // region, and a cycle between two connectors is a stack overflow.
    final seen = <String>{};

    void walk(File file, String? owner) {
      if (!seen.add(sourceIndex.keyOf(file.path))) {
        return;
      }

      final unit = sourceIndex.unitFor(file);

      final vm = _VmVisitor(localFunctionBodies(unit));
      unit.accept(vm);

      // What the file dispatches, against what the walk got to. The difference
      // is reported rather than dropped: a region with no use case gets no lane
      // and vanishes, and a map that is quietly six regions short is read as a
      // map of a page that is small. See [UntracedDispatch].
      //
      // Compared as *sets of call sites*, never as counts. One helper reached
      // from two `_Vm` fields is a shape `_VmVisitor` supports on purpose, and
      // it makes attributions outnumber call sites — subtracting tallies then
      // reads as "nothing missing" and hides a genuinely unreachable dispatch
      // elsewhere in the same file.
      final all = dispatchesIn(file);
      final missed = all.callSites.difference(vm.attributed);
      if (missed.isNotEmpty) {
        untraced.add(
          UntracedDispatch(
            connectorClass: owner ?? connectorClass,
            count: missed.length,
          ),
        );
      }

      for (final found in vm.useCases) {
        final useCase = owner == null
            ? found
            : UseCase(name: found.name, steps: found.steps, owner: owner);
        useCases.add(useCase);
        for (final step in useCase.steps) {
          final slot = (owner, step.target);
          if (step.isNavigation || !resolved.add(slot)) {
            continue;
          }
          final (:info, :inferred) = _actionFor(step, all.actionFiles, file);
          // By spelling while a spelling means one action on the page. A
          // second region whose `SetEmailAction` imports another file's has
          // one of its own, named for the region, so each region's lane
          // shows what its own dispatch does.
          // A third region reaching the second one's action shares its key.
          var key = step.target;
          if (actions[key] case final other? when !_sameAction(other, info)) {
            final spelled = key;
            key = actions.keys.firstWhere(
              (k) =>
                  k.startsWith('$spelled (') && _sameAction(actions[k]!, info),
              orElse: () =>
                  '$spelled '
                  '(${useCase.region ?? UseCase.regionOf(connectorClass)})',
            );
            keys[slot] = key;
          }
          actions.putIfAbsent(key, () => info);
          (inferred ? byName : read).add(key);
        }
      }

      // Depth-first in source order, so the regions read down the page the way
      // its slots are written.
      for (final nested in _connectorsIn(unit, file.parent).entries) {
        if (seen.contains(sourceIndex.keyOf(nested.value.path))) {
          continue;
        }
        regionFiles[nested.key] = nested.value.path;
        walk(nested.value, nested.key);
      }
    }

    walk(connectorFile, null);

    return PageFlow(
      page: page,
      connectorClass: connectorClass,
      pageClass: pageClass,
      useCases: useCases,
      actions: actions,
      actionKeys: keys,
      inferred: byName.difference(read),
      connectorFile: connectorFile.path,
      regionFiles: regionFiles,
      untraced: untraced,
    );
  }

  /// Whether [a] and [b] are one action: one class in one file. Two bare
  /// names — nothing frx could read — are one when they are spelled alike,
  /// which is all either says.
  static bool _sameAction(ActionInfo a, ActionInfo b) =>
      a.file == b.file && a.className == b.className;

  /// The connector classes constructed inside [unit], by class name, in source
  /// order — each resolved to the file its import points at.
  ///
  /// **Constructions, not imports.** A connector importing another proves
  /// nothing about composition: a sidebar imports six action files it never
  /// builds. What makes a region part of a page is that the page's connector
  /// *builds* it — as a slot argument, or inside the `switch` a content region
  /// uses to pick one of eight views.
  ///
  /// Only `app`'s connectors can appear: `ui` does not depend on `app`, so a
  /// slot is filled where the widget tree is assembled and nowhere else.
  Map<String, File> _connectorsIn(CompilationUnit unit, Directory from) {
    final built = connectorNamesIn(unit);
    if (built.isEmpty) {
      return const {};
    }

    return {
      for (final c in _importedClasses(unit, from, '_connector.dart'))
        if (built.contains(c.name)) c.name: c.file,
    };
  }

  /// Every `dispatch*(...)` in [file], paired with the action files its imports
  /// resolve to — read once per scope, however many passes ask.
  ///
  /// The same read [read] performs on a connector, for a source that is not
  /// one. A service dispatcher dispatches into the store exactly as a
  /// view-model does, but it has no `_Vm` and no page — so a reader that only
  /// walks connectors reports its actions as dispatched by nobody.
  DispatchRead dispatchesIn(File file) =>
      _scoped.dispatches[sourceIndex.keyOf(file.path)] ??= () {
        final unit = sourceIndex.unitFor(file);
        final v = DispatchVisitor();
        unit.accept(v);
        return (
          steps: v.steps,
          callSites: v.callSites,
          actionFiles: _actionFilesOf(file, unit),
        );
      }();

  /// What [step], dispatched from [file] under its [imports], does — the
  /// action [ActionIndex.resolve] says it means, so a page's diagram and the
  /// graph cannot disagree about it, and whether that was a match by name
  /// alone, which the graph marks inferred and so must the flow.
  ///
  /// An import naming a file the index does not list is read there: an
  /// app-level action is the one kind that can navigate, and a bare name for
  /// it would lose what it writes and the hop it makes. A bare name when it
  /// means nothing frx can read.
  ({ActionInfo info, bool inferred}) _actionFor(
    DispatchStep step,
    Map<String, File> imports,
    File file,
  ) {
    final bare = (info: ActionInfo(className: step.target), inferred: false);
    final className = step.className;
    if (step.opaque || className == null) {
      return bare;
    }
    final imported = imports[step.importedName];
    final resolved = actionIndex.resolve(
      className,
      imported: imported,
      dispatcher: file,
    );
    if (resolved != null) {
      return (info: resolved.action.info, inferred: resolved.inferred);
    }
    return switch (imported == null
        ? null
        : actionIndex.declaredIn(imported, className)) {
      final info? => (info: info, inferred: false),
      null => bare,
    };
  }

  /// Every action under the workspace's substates, for the one rule a
  /// dispatch is resolved by — see [ActionIndex.resolve].
  ///
  /// One per index scope, like everything read here: its listing is a
  /// snapshot of `redux/`, and a reader running inside another's scope — the
  /// page walk inside the graph's — shares it rather than reading the actions
  /// again.
  ActionIndex get actionIndex =>
      _scoped.actionIndex ??= ActionIndex(workspace, readActionsWithImports);

  /// What this reader has read in the index scope it is running in.
  ///
  /// Keyed on the scope's index, so it cannot outlive the snapshot its trees
  /// came from; outside a scope every lookup gets a fresh index, and so a
  /// fresh memo — the index's own rule for a caller that has not said how
  /// long its snapshot is good for.
  _Scoped get _scoped => _perScope[sourceIndex] ??= _Scoped();

  final _perScope = Expando<_Scoped>();

  /// Every action class [file] declares — see [readActionsIn] for why a file
  /// is not one action — plus the action files its imports resolve to, from
  /// one parse: a caller following cascades needs both what an action
  /// dispatches and which file each dispatched name refers to.
  ActionsRead readActionsWithImports(File file) {
    final unit = sourceIndex.unitFor(file);
    return (
      infos: readActionsIn(unit, file, composed: _composed),
      actionFiles: _actionFilesOf(file, unit),
    );
  }

  /// The substates `AppState` composes, so a `copyWith` on anything else is
  /// not read as a write — or null when there is no `AppState` to ask, and
  /// every write the shapes match is kept.
  late final Set<String>? _composed =
      _givenComposed ??
      () {
        try {
          return {
            for (final s in AppStateSource.of(workspace).readSubstates())
              s.field,
          };
        } on FrxRefusal {
          return null;
        }
      }();

  final Set<String>? _givenComposed;

  /// Map of `ActionClassName` → file, built from the `_action.dart` imports of
  /// [file], whose tree is [unit]. A
  /// `package:business/redux/x/actions/y_action.dart` import maps to
  /// `<root>/business/lib/redux/x/actions/y_action.dart`.
  ///
  /// Keyed by the name the file uses — `login.SetEmailAction` for a class
  /// imported `as login` — which is what [DispatchStep.importedName] looks it
  /// up by.
  Map<String, File> _actionFilesOf(File file, CompilationUnit unit) =>
      _scoped.actionFiles[sourceIndex.keyOf(file.path)] ??= {
        for (final c in _importedClasses(unit, file.parent, '_action.dart'))
          c.prefix == null ? c.name : '${c.prefix}.${c.name}': c.file,
      };

  /// Every file an import of [unit] resolves to on disk, by canonical path.
  ///
  /// For a reader that needs to know which files a file *can* see — the graph
  /// following a `openSettings(context)` call to the file that declares it —
  /// rather than which classes they declare.
  Set<String> importedFilesOf(CompilationUnit unit, Directory from) => {
    for (final directive in unit.directives.whereType<ImportDirective>())
      if (directive.uri.stringValue case final uri?)
        if (_resolveImport(uri, from) case final file?
            when sourceIndex.exists(file.path))
          sourceIndex.keyOf(file.path),
  };

  /// Every class each import of [unit] ending in [suffix] declares, paired
  /// with the file the import resolves to, in import order. Imports that
  /// resolve to nothing on disk, or to a file declaring no class, are skipped.
  ///
  /// **Every public class, not the first.** An action file holds its public
  /// action and, often, a second one that belongs with it; a connector file
  /// may hold two connectors. Mapped by its first class alone,
  /// `CloseTaskAction` imported through `open_task_action.dart` resolved to
  /// nothing, and a dispatch of it was reported as a class no import declares
  /// — three lines under the import that does.
  ///
  /// [from] is the directory holding the source, needed for relative imports:
  /// a connector lives in `app` and reaches actions by package uri, but a
  /// service lives *inside* `business` and reaches them by `../../`.
  ///
  /// **Through a barrel too.** An import of `package:business/todos.dart`
  /// that `export`s the action files brings their classes in just as an
  /// import of each would, and read by suffix alone every action dispatched
  /// that way was one no import declares — an orphan, with the barrel three
  /// lines up. So an import that does not end in [suffix] is followed through
  /// its `export`s, transitively, honouring `show` and `hide`; each file once
  /// per import, so two barrels exporting each other terminate.
  ///
  /// **With the import's prefix.** A class imported `as login` is named
  /// `login.SetEmailAction` in the file and not `SetEmailAction`, and a
  /// second one of that name imported `as reg` is a different class.
  Iterable<({String? prefix, String name, File file})> _importedClasses(
    CompilationUnit unit,
    Directory from,
    String suffix,
  ) sync* {
    for (final directive in unit.directives.whereType<ImportDirective>()) {
      final uri = directive.uri.stringValue;
      if (uri == null) {
        continue;
      }
      final prefix = directive.prefix?.name;
      final visible = _Combinators.of(directive);
      for (final (name, file) in _broughtIn(uri, from, suffix)) {
        if (visible.allows(name)) {
          yield (prefix: prefix, name: name, file: file);
        }
      }
    }
  }

  /// What an unrestricted import of [uri] brings in that lives in a file
  /// ending in [suffix] — walked once per scope, since every importer of a
  /// barrel asks the same. The import's own `show` and `hide` filter the
  /// answer.
  List<(String, File)> _broughtIn(String uri, Directory from, String suffix) {
    final file = _resolveImport(uri, from);
    if (file == null) {
      return const [];
    }
    // Whether the import is followed is read off the uri, so it is part of
    // the question.
    return _scoped.broughtIn[(file.path, suffix, uri.endsWith(suffix))] ??= [
      ..._classesThrough(uri, from, suffix, _Combinators.none, {}),
    ];
  }

  /// The public classes [uri] brings in that live in a file ending in
  /// [suffix] — the file's own when it is one, else those its `export`s
  /// reach. [visible] is what the directives on the way let through.
  Iterable<(String, File)> _classesThrough(
    String uri,
    Directory from,
    String suffix,
    _Combinators visible,
    Set<String> seen,
  ) sync* {
    final file = _resolveImport(uri, from);
    if (file == null || !sourceIndex.exists(file.path)) {
      return;
    }

    if (uri.endsWith(suffix)) {
      for (final name in _publicClassesOf(file)) {
        if (visible.allows(name)) {
          yield (name, file);
        }
      }
      return;
    }

    if (!seen.add(sourceIndex.keyOf(file.path))) {
      return;
    }
    for (final export in _exportsOf(file)) {
      final next = export.uri.stringValue;
      if (next == null) {
        continue;
      }
      yield* _classesThrough(
        next,
        file.parent,
        suffix,
        visible.then(_Combinators.of(export)),
        seen,
      );
    }
  }

  /// The public classes [file] declares, once per scope: every file importing
  /// it asks. A private class is the library's own — an import does not bring
  /// it in, so a `_Started` there is not the `_Started` the importer names.
  List<String> _publicClassesOf(File file) =>
      _scoped.publicClasses[sourceIndex.keyOf(file.path)] ??= [
        for (final cls in classesIn(sourceIndex.unitFor(file)))
          if (!cls.namePart.typeName.lexeme.startsWith('_'))
            cls.namePart.typeName.lexeme,
      ];

  /// The `export`s of [file], once per scope. Checked on the text before it is
  /// parsed: most imports are not barrels, and a file with no `export` in it
  /// has nothing to follow.
  List<ExportDirective> _exportsOf(File file) =>
      _scoped.exports[sourceIndex.keyOf(file.path)] ??= [
        ...?sourceIndex
            .unitIf(file, (s) => holdsWord(s, 'export'))
            ?.directives
            .whereType<ExportDirective>(),
      ];

  /// The project file [uri], written in a file in [from], names — or null for
  /// a `dart:` library or a package that is not the project's.
  ///
  /// A `package:` URI by the package's name, which is its pubspec's and not
  /// its folder's: `business/` may hold `package:acme_business`.
  File? _resolveImport(String uri, Directory from) {
    final target = workspaceTarget(
      uri,
      // Only the directory of the importing file is read.
      from: p.join(from.path, '_'),
      packages: _packages,
    );
    return target == null ? null : File(target);
  }

  /// Package name → `lib/`, read once: every import of every file the walk
  /// reaches is resolved against it.
  ///
  /// The packages the workspace knows by role, and every other package
  /// directly under the root beside them, by its pubspec's name. A `core/`
  /// holding shared actions, or a barrel re-exporting them, is imported by
  /// name like any of the seven — and left unresolved, every action reached
  /// through it is matched by name at best and dispatched by nobody at
  /// worst.
  late final Map<String, String> _packages = {
    for (final dir in sourceIndex.directoriesIn(workspace.root))
      if (FrxWorkspace.packageNameIn(dir) case final name?)
        if (Directory(p.join(dir.path, 'lib')) case final lib
            when lib.existsSync())
          name: p.normalize(lib.absolute.path),
    ...workspace.packageLibs(),
  };
}

/// What one [FlowReader] has read in one index scope, by canonical path.
class _Scoped {
  ActionIndex? actionIndex;
  final dispatches = <String, DispatchRead>{};
  final actionFiles = <String, Map<String, File>>{};
  final publicClasses = <String, List<String>>{};
  final exports = <String, List<ExportDirective>>{};
  final broughtIn = <(String, String, bool), List<(String, File)>>{};
}

/// Finds the `_Vm(...)` construction and treats each named argument as one
/// user-facing interaction.
///
/// Each argument is read with the file's own function table in hand, so a
/// callback assembled by a helper on the factory is followed rather than
/// missed — see [DispatchVisitor].
class _VmVisitor extends RecursiveAstVisitor<void> {
  _VmVisitor(this._locals);

  final Map<String, AstNode> _locals;
  final useCases = <UseCase>[];

  /// Every `dispatch*(` call site any use case here accounts for.
  ///
  /// A set and not a count, because the same site legitimately answers for two
  /// fields — see the accounting in [FlowReader.read].
  final attributed = <int>{};

  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.target == null && node.methodName.name == '_Vm') {
      for (final a in node.argumentList.arguments.whereType<NamedArgument>()) {
        // A visited set per argument, not per file: two fields may legitimately
        // both go through the same row helper, and each is its own use case.
        final v = DispatchVisitor(a.argumentExpression, _locals);
        a.argumentExpression.accept(v);
        if (v.steps.isEmpty) {
          continue;
        }
        attributed.addAll(v.callSites);
        useCases.add(UseCase(name: a.name.lexeme, steps: v.steps));
      }
    }
    super.visitMethodInvocation(node);
  }
}

/// What a chain of `import`/`export` directives lets through by name: the
/// `show` lists intersect, the `hide` lists add up.
class _Combinators {
  const _Combinators(this._shown, this._hidden);

  /// The combinators on one directive.
  factory _Combinators.of(NamespaceDirective directive) {
    Set<String>? shown;
    final hidden = <String>{};
    for (final c in directive.combinators) {
      if (c is ShowCombinator) {
        final names = {for (final n in c.shownNames) n.name};
        shown = shown == null ? names : shown.intersection(names);
      } else if (c is HideCombinator) {
        hidden.addAll(c.hiddenNames.map((n) => n.name));
      }
    }
    return _Combinators(shown, hidden);
  }

  /// Lets everything through.
  static const none = _Combinators(null, <String>{});

  /// Null when nothing on the way said `show`.
  final Set<String>? _shown;
  final Set<String> _hidden;

  bool allows(String name) =>
      (_shown?.contains(name) ?? true) && !_hidden.contains(name);

  /// These, then [next] one directive further along.
  _Combinators then(_Combinators next) => _Combinators(
    switch ((_shown, next._shown)) {
      (final a?, final b?) => a.intersection(b),
      (final a, final b) => a ?? b,
    },
    {..._hidden, ...next._hidden},
  );
}
