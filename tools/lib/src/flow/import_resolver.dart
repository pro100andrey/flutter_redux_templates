/// Which project files an import brings into a file, and which classes it
/// brings in from them — by the text of the directives, through barrels.
library;

import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../ast/workspace_uri.dart';
import '../util/text_search.dart';
import '../workspace/frx_workspace.dart';

/// Resolves the imports of one workspace's files.
class ImportResolver {
  ImportResolver(this.workspace);

  final FrxWorkspace workspace;

  /// What has been resolved in the index scope this is running in — keyed on
  /// the scope's index, so it cannot outlive the snapshot it was read from.
  _Resolved get _scoped => _perScope[sourceIndex] ??= _Resolved();

  final _perScope = Expando<_Resolved>();

  /// Map of `ActionClassName` → file, built from the `_action.dart` imports of
  /// [file], whose tree is [unit]. A
  /// `package:business/redux/x/actions/y_action.dart` import maps to
  /// `<root>/business/lib/redux/x/actions/y_action.dart`.
  ///
  /// Keyed by the name the file uses — `login.SetEmailAction` for a class
  /// imported `as login` — which is what `DispatchStep.importedName` looks it
  /// up by.
  Map<String, File> actionFilesOf(File file, CompilationUnit unit) =>
      _scoped.actionFiles[sourceIndex.keyOf(file.path)] ??= {
        for (final c in importedClasses(unit, file.parent, '_action.dart'))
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
  Iterable<({String? prefix, String name, File file})> importedClasses(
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

/// What one [ImportResolver] has read in one index scope, by canonical path.
class _Resolved {
  final actionFiles = <String, Map<String, File>>{};
  final publicClasses = <String, List<String>>{};
  final exports = <String, List<ExportDirective>>{};
  final broughtIn = <(String, String, bool), List<(String, File)>>{};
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
