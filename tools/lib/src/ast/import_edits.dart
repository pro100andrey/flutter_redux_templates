/// Adding and removing the import directives of a source string: where a new
/// one goes, and when an old one has lost its last user.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'ast_edit.dart';
import 'directives.dart';
import 'source_index.dart';

/// Where to splice a new `import '$uri';` into [unit], keeping it sorted
/// within its section: `dart:`/`package:` imports sort together above relative
/// ones.
///
/// Private to [addImports], because it places an import among the ones it can
/// see: a second one computed against the same parse may name the same offset.
///
/// Note: sorting is by `String.compareTo` (UTF-16 code units), which matches
/// `directives_ordering` for the lowercase `package:`/snake_case paths this
/// tool generates; a pre-existing import with uppercase/digit segments could be
/// ordered slightly differently.
Edit _importInsertion(CompilationUnit unit, String uri) {
  final imports = importsOf(unit);
  bool isPackage(String u) => u.startsWith('dart:') || u.startsWith('package:');
  final incomingIsPackage = isPackage(uri);

  final section = imports
      .where((d) => isPackage(d.uri.stringValue ?? '') == incomingIsPackage)
      .toList();

  // Before the first same-section import that sorts after us.
  for (final d in section) {
    if ((d.uri.stringValue ?? '').compareTo(uri) > 0) {
      return Edit.insert(_directiveStart(d), "import '$uri';\n");
    }
  }
  // Otherwise after the last import already in our section.
  if (section.isNotEmpty) {
    return Edit.insert(
      endOfLastLine(section.last),
      "\nimport '$uri';",
    );
  }
  // Section empty: no imports at all → see [_firstImport]; a package import
  // leads the existing (relative-only) block; a relative import starts a new
  // block below.
  if (imports.isEmpty) {
    return _firstImport(unit, uri);
  }

  return incomingIsPackage
      ? Edit.insert(_directiveStart(imports.first), "import '$uri';\n")
      : Edit.insert(endOfLastLine(imports.last), "\n\nimport '$uri';");
}

/// Where the first import of [unit] goes: after its `library` directive and
/// ahead of any export or part, or below the file's preamble when it has no
/// directives — see [_preambleEnd].
///
/// An import above `library;` does not parse — the directive has to come
/// first — and nor does one below a `part`. Exports may legally precede an
/// import, but the lints this repository runs keep them in a section after.
Edit _firstImport(CompilationUnit unit, String uri) {
  final directives = unit.directives;
  final follower = directives
      .where((d) => d is ExportDirective || d is PartDirective)
      .firstOrNull;
  if (follower != null) {
    return Edit.insert(_directiveStart(follower), "import '$uri';\n\n");
  }
  final leader = directives.lastOrNull;
  if (leader != null) {
    return Edit.insert(endOfLastLine(leader), "\n\nimport '$uri';");
  }
  final preamble = _preambleEnd(unit);
  return preamble == 0
      ? Edit.insert(0, "import '$uri';\n")
      : Edit.insert(preamble, "\n\nimport '$uri';");
}

/// The end of what has to stay above a directive-less file's first import, or
/// 0 when nothing does.
///
/// Three things open a file and are not the declaration below them: a `#!`
/// line, which the language only accepts first; a `// @dart=` override, which
/// stops being one once anything but a comment precedes it — an import above
/// it silently put the file back on the package's language version; and a
/// header comment — a licence, say — which the blank line under it sets apart
/// from the code. A comment with no blank line under it is about the
/// declaration it sits on, and a doc comment always is, so both stay with it.
int _preambleEnd(CompilationUnit unit) {
  final script = unit.scriptTag;
  var end = script?.end ?? 0;
  final first = script?.endToken.next ?? unit.beginToken;
  final lines = unit.lineInfo;
  for (Token? c = first.precedingComments; c != null; c = c.next) {
    if (c.lexeme.startsWith('///') || c.lexeme.startsWith('/**')) {
      break;
    }
    final next = c.next?.offset ?? first.offset;
    final gap =
        lines.getLocation(next).lineNumber -
        lines.getLocation(c.end).lineNumber;
    if (identical(c, unit.languageVersionToken) || gap > 1) {
      end = c.end;
    }
  }
  return end;
}

/// Whether an import is still needed by the source it was pruned from, given
/// that source with its own import block blanked out.
///
/// A predicate rather than a pattern because the two questions it answers are
/// not the same shape. "Does anything still say `IList`" is a regex; "does
/// anything still name a type that lives in `result.dart`" is a lookup against
/// the project — a sealed union's cases sit in the file its union names, and no
/// pattern derived from the URI alone knows that.
typedef ImportProbe = bool Function(String body);

/// Removes each import [probes] names that nothing outside the import block
/// still needs — the inverse of [addImports], for an edit that took the last
/// user of a type away.
///
/// An import with no entry in [probes] is left alone, so this can only ever
/// prune what a caller has claimed to understand — pruning by "does the name
/// appear" alone would take `freezed_annotation` out of every file, since
/// nothing spells `FreezedAnnotation`.
///
/// The probe runs against [source] with its import directives blanked out: an
/// import line names its own type, and matching that would keep every import
/// alive forever. Every removal is computed against one parse and applied in
/// one batch, because [applyEdits] splices highest-offset-first and a
/// per-import apply loop would carry stale offsets after the first splice.
({String source, List<String> changes}) pruneImports(
  String source,
  Map<String, ImportProbe> probes,
) {
  if (probes.isEmpty) {
    return (source: source, changes: const []);
  }

  final imports = importsOf(parseText(source));
  final body = applyEdits(source, [
    for (final imp in imports) Edit.replace(imp.offset, imp.end, ''),
  ]);

  final edits = <Edit>[];
  final changes = <String>[];
  for (final imp in imports) {
    final uri = imp.uri.stringValue ?? '';
    final probe = probes[uri];
    if (probe == null || probe(body)) {
      continue;
    }
    edits.add(removeDirective(source, imp));
    changes.add("import '$uri'");
  }

  return edits.isEmpty
      ? (source: source, changes: const [])
      : (source: applyEdits(source, edits), changes: changes);
}

/// Adds every one of [uris] that [source] does not already import, and reports
/// the ones it added.
///
/// One re-parse per import, which is the whole point. An import is placed
/// among the ones it can see, so two insertions computed against the same
/// parse can name the same offset — and then which of them lands first is the
/// order they were listed in, not sorted order. Adding
/// `package:collection/collection.dart` and
/// `package:fast_immutable_collections/…` to a file importing only
/// `package:freezed_annotation/…` put both before `freezed_annotation` at
/// offset 0, and emitted `fast_immutable_collections` above `collection`.
///
/// The only way an import is added in this tier: every editor that needs one
/// comes here.
///
/// Runs *after* the structural edits, never before: every structural offset in
/// this tier points into a body below the import block, and an import spliced
/// in first moves it.
///
/// **An import of the URI is not always the import.** Every name frx writes is
/// bare, so an import reached only through a prefix supplies none of them, and
/// a plain one is added beside it. [names] says, per URI, which names the edit
/// wrote that it supplies: an import whose `show` leaves one out grows it, one
/// whose `hide` names it lets go of it. Without that, `ISet` written into a
/// file importing the package `show IList` was reported as imported and did
/// not compile. A URI with no entry in [names] is taken at its word — which
/// names a `show` must list is not something the URI alone can say.
({String source, List<String> changes}) addImports(
  String source,
  Iterable<String> uris, {
  Map<String, Set<String>> names = const {},
}) {
  var result = source;
  final changes = <String>[];
  for (final uri in uris) {
    final unit = parseText(result);
    final wanted = names[uri] ?? const <String>{};
    final bare = [
      for (final d in importsOf(unit))
        if (d.uri.stringValue == uri && d.prefix == null) d,
    ];
    if (bare.any((d) => _keptOut(d, wanted).isEmpty)) {
      continue;
    }
    if (bare.firstOrNull case final d?) {
      final missing = _keptOut(d, wanted);
      result = applyEdits(result, _exposing(result, d, missing));
      changes.add("import '$uri' exposes ${missing.join(', ')}");
      continue;
    }
    result = applyEdits(result, [_importInsertion(unit, uri)]);
    changes.add("import '$uri';");
  }
  return (source: result, changes: changes);
}

/// The names among [wanted] that [import]'s `show` and `hide` keep out.
Set<String> _keptOut(ImportDirective import, Set<String> wanted) {
  var visible = wanted;
  for (final combinator in import.combinators) {
    switch (combinator) {
      case ShowCombinator(:final shownNames):
        final shown = {for (final n in shownNames) n.name};
        visible = visible.intersection(shown);
      case HideCombinator(:final hiddenNames):
        final hidden = {for (final n in hiddenNames) n.name};
        visible = visible.difference(hidden);
    }
  }
  return wanted.difference(visible);
}

/// The edits that make [import] expose [missing]: each `show` lists them, and
/// each `hide` stops naming them — the whole clause going when nothing is
/// left in it, since an empty `hide` does not parse.
List<Edit> _exposing(
  String source,
  ImportDirective import,
  Set<String> missing,
) {
  final edits = <Edit>[];
  for (final combinator in import.combinators) {
    switch (combinator) {
      case ShowCombinator(:final shownNames):
        final absent = missing.where(
          (n) => !shownNames.any((s) => s.name == n),
        );
        if (absent.isNotEmpty) {
          edits.add(Edit.insert(shownNames.last.end, ', ${absent.join(', ')}'));
        }
      case HideCombinator(:final hiddenNames):
        final named = hiddenNames.where((h) => missing.contains(h.name));
        if (named.length == hiddenNames.length) {
          final start = combinator.beginToken.previous!.end;
          edits.add(Edit.replace(start, combinator.end, ''));
        } else if (named.isNotEmpty) {
          edits.addAll(removeListItems(source, named));
        }
    }
  }
  return edits;
}

/// Removes a whole top-level [directive] (e.g. an `import`), consuming the line
/// break that follows so no blank line is left behind.
///
/// From [_directiveStart], so a doc comment above it stays: with no `library;`
/// the library's own doc is attached to the first directive, and the first
/// import going took the doc with it.
Edit removeDirective(String source, Directive directive) => Edit.replace(
  _directiveStart(directive),
  pastLineBreak(source, directive.end),
  '',
);

/// Where [directive] itself begins — its annotations included, the doc comment
/// above it not.
///
/// `offset` is the doc comment's, and a doc on the first directive of a file
/// with no `library;` is the library's doc: dartdoc reads it that way, and an
/// edit anchored there splices above or through it.
int _directiveStart(Directive directive) => declarationStart(directive);
