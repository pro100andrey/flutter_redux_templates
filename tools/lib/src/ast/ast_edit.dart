/// Character-offset splices over a source string, and the list, declaration
/// and import edits every editor in this tier is built from.
///
/// The outcomes those editors return live in `edit_outcome.dart` and are
/// exported from here, because that is where every caller found them.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import '../util/refusal.dart';
import 'directives.dart';
import 'source_index.dart';

export 'edit_outcome.dart';

/// A text edit over a source string: replace `[start, end)` with [text].
/// An insertion is the degenerate case where `start == end`.
///
/// Shared by `AppStateSource` and `SelectorsSource` so the splice invariant
/// (apply highest-offset-first) lives in exactly one place.
class Edit {
  const Edit.insert(int at, this.text) : start = at, end = at;
  const Edit.replace(this.start, this.end, this.text);

  final int start;
  final int end;
  final String text;
}

/// Applies [edits] to [source], highest `start` first so earlier offsets stay
/// valid as later ones are spliced.
///
/// Edits must not overlap, and that is checked rather than trusted: a second
/// splice over a range the first already rewrote lands in text that is no
/// longer there, and the output is corrupt in a way nothing downstream
/// notices — a doc line retyped twice read `[Stringk]`, two list removals
/// sharing a comma took the list's `]`. Throws [StateError] naming both ranges.
///
/// Edits that merely touch are fine. Insertions at one offset land in the
/// order given, and one at the start of a replaced range lands before the
/// replacement rather than inside the text it replaces.
String applyEdits(String source, List<Edit> edits) {
  final ordered = [...edits.indexed]
    ..sort((a, b) {
      final (i, x) = a;
      final (j, y) = b;
      final byStart = x.start.compareTo(y.start);
      if (byStart != 0) {
        return byStart;
      }
      final byEnd = x.end.compareTo(y.end);
      return byEnd != 0 ? byEnd : i.compareTo(j);
    });
  for (var k = 1; k < ordered.length; k++) {
    final (_, a) = ordered[k - 1];
    final (_, b) = ordered[k];
    if (a.end > b.start) {
      throw StateError(
        'edits overlap: [${a.start}, ${a.end}) and [${b.start}, ${b.end})',
      );
    }
  }

  var result = source;
  for (final (_, e) in ordered.reversed) {
    result = result.replaceRange(e.start, e.end, e.text);
  }
  return result;
}

/// Splices [element] into a comma-separated list — formal parameters, arguments
/// or collection elements — at an offset that stays valid whether or not the
/// list already carries a trailing comma.
///
/// Inserting *at* [closer] is the trap this exists to close. A list whose last
/// element has no trailing comma — `{String? value}`, or a single-element set
/// that `dart format` collapsed onto one line — fuses with the new text:
/// `valueString? nickname`, `LogInRoute.nameHomeRoute.name`. The result does
/// not parse, and nothing downstream of the splice notices. Appending *after*
/// the last element with a leading comma is correct in both shapes; only an
/// empty list has to insert before [closer].
///
/// Pass [before] to insert ahead of a particular element instead, for a list
/// with a member that has to stay last (`wait` on `AppState`).
///
/// This rule was discovered independently three times and missed twice before
/// it lived here; [removeListItem] is its inverse.
Edit insertIntoList({
  required Iterable<AstNode> elements,
  required Token closer,
  required String element,
  AstNode? before,
}) {
  if (before != null) {
    return Edit.insert(before.offset, '$element, ');
  }
  final last = elements.isEmpty ? null : elements.last;
  return last == null
      ? Edit.insert(closer.offset, '$element,')
      : Edit.insert(last.end, ', $element');
}

/// Removes [node] from a comma-separated list (formal parameters, arguments, or
/// collection/set elements), taking one adjacent comma with it so the list
/// stays syntactically valid. Prefers the trailing comma; falls back to a
/// leading one; a lone element is removed on its own. When the item occupied a
/// line by itself (as formatted multi-line lists put each element), the leading
/// indentation and trailing line break go too, so no blank line is left behind.
/// The inverse of the list insertions done by the `wire*` methods.
///
/// One element of a list only: for several, [removeListItems].
Edit removeListItem(String source, AstNode node) =>
    _removeRun(source, node, node);

/// [removeListItem] for several elements of one list at once.
///
/// Not a loop over it. The last element of `[a, b, c]` has no trailing comma,
/// so alone it takes the one before it — which is the comma `b` takes when it
/// goes too — and the two splices then claim one character between them.
/// Each run of neighbours goes as a single removal instead, taking one comma
/// for the whole run by the same rule. An element named twice goes once.
List<Edit> removeListItems(String source, Iterable<AstNode> nodes) {
  final sorted = {...nodes}.toList()
    ..sort((a, b) => a.offset.compareTo(b.offset));
  final edits = <Edit>[];
  for (var first = 0; first < sorted.length;) {
    var last = first;
    while (last + 1 < sorted.length &&
        _neighbours(sorted[last], sorted[last + 1])) {
      last++;
    }
    edits.add(_removeRun(source, sorted[first], sorted[last]));
    first = last + 1;
  }
  return edits;
}

/// Splices the named parameter [element] into [params] — a constructor's or a
/// factory's — opening a `{…}` group when there is none.
///
/// [insertIntoList] is right only once the group exists. Before that, the
/// list's own elements are the positional parameters, and spliced among them a
/// `required T x` is positional — which does not parse — or, at `)` after
/// `int id`, fuses: `(int id{String? note})`. An empty `()` is every
/// generated `_Vm`'s shape, and frx's own removal of a last named field leaves
/// the positional one.
///
/// [before] puts it ahead of a named parameter that has to stay last —
/// `super.key`, `wait`.
///
/// Throws [FrxRefusal] for a list with an `[optional]` group: Dart allows that
/// or a named one, never both, so there is no place the parameter could go.
Edit insertNamedParameter(
  FormalParameterList params,
  String element, {
  FormalParameter? before,
}) {
  final named = params.parameters.where((p) => p.isNamed).toList();
  if (named.isNotEmpty) {
    return insertIntoList(
      elements: named,
      closer: params.rightDelimiter!,
      element: element,
      before: before != null && before.isNamed ? before : null,
    );
  }
  if (params.parameters.any((p) => p.isOptionalPositional)) {
    throw FrxRefusal(
      '`${params.toSource()}` takes optional positional parameters, which '
      'Dart does not allow alongside named ones — add `$element` by hand',
    );
  }

  final last = params.parameters.lastOrNull;
  if (last == null) {
    return Edit.insert(params.rightParenthesis.offset, '{$element}');
  }
  // A comma may already follow it, and one after the group does not parse.
  final comma = last.endToken.next!;
  return comma.lexeme == ','
      ? Edit.insert(comma.end, ' {$element}')
      : Edit.insert(last.end, ', {$element}');
}

/// Removes [param] from [params], and with it the `{…}` or `[…]` it was the
/// last one inside — an empty group does not parse.
///
/// The group is the one [param] is in, which is not the same as the ones that
/// share its `isNamed`: a required positional parameter is in none, and
/// counted as the last of "the unnamed ones" it took the named group of
/// `(int id, {String? fallback})` with it instead of itself.
Edit removeParameter(
  String source,
  FormalParameterList params,
  FormalParameter param,
) {
  // `required` named parameters are in the `{…}` too, and not `isOptional`.
  bool grouped(FormalParameter p) => p.isNamed || p.isOptionalPositional;
  if (!grouped(param) || params.parameters.where(grouped).length > 1) {
    return removeListItem(source, param);
  }

  // The group's delimiters and all inside, and the comma that separated it
  // from the positional parameters before it: `(int id, )` parses, but is
  // what `--no-format` would then keep.
  var start = params.leftDelimiter!.offset;
  final before = indentationStart(source, start);
  if (before > 0 && source[before - 1] == ',') {
    start = before - 1;
  }
  return Edit.replace(start, params.rightDelimiter!.end, '');
}

/// Whether [b] follows [a] in their list with only the comma between them.
bool _neighbours(AstNode a, AstNode b) {
  final comma = a.endToken.next;
  return comma != null &&
      comma.lexeme == ',' &&
      identical(comma.next, b.beginToken);
}

/// Removes the elements from [first] to [last], and one comma beside them.
Edit _removeRun(String source, AstNode first, AstNode last) {
  var start = first.offset;
  var end = last.end;
  final after = last.endToken.next;
  final before = first.beginToken.previous;
  if (after != null && after.lexeme == ',') {
    end = after.end;
  } else if (before != null && before.lexeme == ',') {
    start = before.offset;
  }

  // If nothing but whitespace precedes [start] and follows [end] on their
  // lines, the element stood alone — swallow that whole line.
  final lineStart = indentationStart(source, start);
  final atLineStart = lineStart == 0 || source[lineStart - 1] == '\n';
  var lineEnd = end;
  while (lineEnd < source.length &&
      (source[lineEnd] == ' ' || source[lineEnd] == '\t')) {
    lineEnd++;
  }
  final atLineEnd =
      lineEnd >= source.length ||
      source[lineEnd] == '\n' ||
      source[lineEnd] == '\r';
  if (atLineStart && atLineEnd) {
    return Edit.replace(lineStart, _pastLineBreak(source, lineEnd), '');
  }
  return Edit.replace(start, end, '');
}

/// Appends [member] to [body] — a class's, a mixin's or an extension type's —
/// as its last declaration, on lines of its own.
///
/// [member] is written unindented, lines joined by `\n`: a doc line and the
/// getter under it, say. Each line is indented one level; an empty one stays
/// empty, so a leading blank line sets a field apart from the methods above.
///
/// The `}` is not always on a line of its own — `mixin Selectors {}` — and
/// text written as if it were lands as `{  X get x;\n}`, which `--no-format`
/// then keeps. Where the `}` shares a line with what precedes it, the member
/// opens a new line after that and the `}` gets one of its own.
Edit appendMember(ClassBody body, String member) {
  final lines = member
      .split('\n')
      .map((line) => line.isEmpty ? line : '  $line')
      .join('\n');
  if (body is EmptyClassBody) {
    // `class Foo;` — a body with no braces grows them.
    final semicolon = body.semicolon;
    return Edit.replace(semicolon.offset, semicolon.end, ' {\n$lines\n}');
  }

  final close = (body as BlockClassBody).rightBracket;
  // What the `}` follows: a comment before it counts, so none is swallowed.
  var before = close.previous!.end;
  for (Token? c = close.precedingComments; c != null; c = c.next) {
    before = c.end;
  }
  final lineInfo = (body.root as CompilationUnit).lineInfo;
  final lineStart = lineInfo.getOffsetOfLine(
    lineInfo.getLocation(close.offset).lineNumber - 1,
  );
  return before <= lineStart
      ? Edit.insert(lineStart, '$lines\n')
      : Edit.replace(before, close.offset, '\n$lines\n');
}

/// Removes a whole top-level [directive] (e.g. an `import`), consuming the line
/// break that follows so no blank line is left behind.
///
/// From [directiveStart], so a doc comment above it stays: with no `library;`
/// the library's own doc is attached to the first directive, and the first
/// import going took the doc with it.
Edit removeDirective(String source, Directive directive) => Edit.replace(
  directiveStart(directive),
  _pastLineBreak(source, directive.end),
  '',
);

/// Where [directive] itself begins — its annotations included, the doc comment
/// above it not.
///
/// `offset` is the doc comment's, and a doc on the first directive of a file
/// with no `library;` is the library's doc: dartdoc reads it that way, and an
/// edit anchored there splices above or through it.
int directiveStart(Directive directive) =>
    directive.metadata.firstOrNull?.offset ??
    directive.firstTokenAfterCommentAndMetadata.offset;

/// Where the last line of [node] stops being [node]'s: past any comment that
/// begins on that line.
///
/// What an insertion after a directive anchors on. At `end` the new line came
/// out between `import 'a.dart';` and its `// ignore: …`, and the comment then
/// annotated the import that arrived instead of the one it was written for.
int _endOfLastLine(CompilationUnit unit, AstNode node) {
  final lines = unit.lineInfo;
  final line = lines.getLocation(node.end).lineNumber;
  var end = node.end;
  for (
    Token? c = node.endToken.next?.precedingComments;
    c != null;
    c = c.next
  ) {
    if (lines.getLocation(c.offset).lineNumber != line) {
      break;
    }
    end = c.end;
  }
  return end;
}

/// Removes a whole declaration [node] (a class member or a top-level
/// declaration) along with the indentation before it on its line and the line
/// break after it, so it lifts out without leaving a blank line.
Edit removeDeclaration(String source, AstNode node) => Edit.replace(
  indentationStart(source, node.offset),
  _pastLineBreak(source, node.end),
  '',
);

/// The offset where the spaces and tabs running up to [at] begin — [at] itself
/// when nothing but text precedes it.
///
/// What a removal backs over so the line's indentation goes with the thing it
/// indented; four removals in this tier each wrote the loop.
int indentationStart(String source, int at) {
  var start = at;
  while (start > 0 && (source[start - 1] == ' ' || source[start - 1] == '\t')) {
    start--;
  }
  return start;
}

/// The offset just past the line break at [at], if one is there — `\r\n` as
/// one — or [at] itself.
int _pastLineBreak(String source, int at) {
  var end = at;
  if (end < source.length && source[end] == '\r') {
    end++;
  }

  if (end < source.length && source[end] == '\n') {
    end++;
  }

  return end;
}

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
      return Edit.insert(directiveStart(d), "import '$uri';\n");
    }
  }
  // Otherwise after the last import already in our section.
  if (section.isNotEmpty) {
    return Edit.insert(
      _endOfLastLine(unit, section.last),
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
      ? Edit.insert(directiveStart(imports.first), "import '$uri';\n")
      : Edit.insert(_endOfLastLine(unit, imports.last), "\n\nimport '$uri';");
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
    return Edit.insert(directiveStart(follower), "import '$uri';\n\n");
  }
  final leader = directives.lastOrNull;
  if (leader != null) {
    return Edit.insert(_endOfLastLine(unit, leader), "\n\nimport '$uri';");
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
