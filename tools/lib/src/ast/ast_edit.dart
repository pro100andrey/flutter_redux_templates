/// Character-offset splices over a source string, and the list, declaration
/// and import edits every editor in this tier is built from.
///
/// The outcomes those editors return live in `edit_outcome.dart` and are
/// exported from here, because that is where every caller found them.
library;

import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/source/line_info.dart';

import '../util/doc_comment.dart';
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
/// Laid out as the neighbour is. Beside an element on a line of its own the new
/// one gets a line of its own too, at the same indentation; appended to that
/// line instead, three fields in a row came out as one line of three, for
/// whoever writes with `--no-format`.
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
    final indent = _ownLineIndent(before);
    return Edit.insert(
      indent == null ? before.offset : _aboveComments(before),
      indent == null ? '$element, ' : '${_indented(element, indent)},\n$indent',
    );
  }
  final last = elements.isEmpty ? null : elements.last;
  if (last == null) {
    return Edit.insert(closer.offset, '$element,');
  }
  final indent = _ownLineIndent(last);
  if (indent == null) {
    return Edit.insert(last.end, ', $element');
  }

  final lines = _linesOf(last);
  final line = '\n$indent${_indented(element, indent)}';
  // Below any comment the last element's line ends with: spliced in at the
  // element, the new one came out between it and the comment written about it.
  final comma = last.endToken.next!;
  if (comma.lexeme == ',') {
    return Edit.insert(_endOfLine(comma, lines), '$line,');
  }
  final comments = _commentsEndingLine(last.endToken, lines);
  return comments.isEmpty
      ? Edit.insert(last.end, ',$line')
      : Edit.replace(
          last.end,
          comments.last.end,
          ', ${comments.map((c) => c.lexeme).join(' ')}$line',
        );
}

/// The indentation of the line [node] opens, or null when something precedes it
/// there.
String? _ownLineIndent(AstNode node) {
  final lines = _linesOf(node);
  final start = lines.getLocation(node.offset);
  // What ends last before the node: a comment above it, or the last token.
  final first = _firstTokenOf(node);
  var before = first.previous;
  for (Token? c = first.precedingComments; c != null; c = c.next) {
    if (c.offset < node.offset) {
      before = c;
    }
  }
  final opens =
      before == null ||
      before.end <= 0 ||
      lines.getLocation(before.end).lineNumber < start.lineNumber;
  return opens ? ' ' * (start.columnNumber - 1) : null;
}

/// The first token of [node] itself: `beginToken` is the doc comment, when
/// there is one, and a comment is not in the chain its neighbours are.
Token _firstTokenOf(AstNode node) => switch (node.beginToken) {
  CommentToken(:final parent?) => parent,
  final token => token,
};

/// Where [node]'s line begins being its own: above the `//` lines that sit on
/// it, which are about it. Spliced in below them, a new element took over the
/// comment saying why the one after it stays last.
int _aboveComments(AstNode node) {
  final lines = _linesOf(node);
  final first = _firstTokenOf(node);
  final previous = first.previous;
  var at = node.offset;
  var line = lines.getLocation(node.offset).lineNumber;
  final above = [
    for (Token? c = first.precedingComments; c != null; c = c.next)
      if (c.offset < node.offset) c,
  ];
  for (final c in above.reversed) {
    final trails = previous != null && _sameLine(previous, c, lines);
    if (trails || lines.getLocation(c.end).lineNumber != line - 1) {
      break;
    }
    at = c.offset;
    line = lines.getLocation(c.offset).lineNumber;
  }
  return at;
}

/// The indentation of the line [token] is on, whatever opens it.
String _lineIndent(Token token, LineInfo lines) {
  var first = token;
  while (first.previous != null &&
      first.previous!.end > 0 &&
      _sameLine(first.previous!, first, lines)) {
    first = first.previous!;
  }
  final column = lines.getLocation(first.offset).columnNumber;
  return ' ' * (column - 1);
}

/// [text] with every line after its first at [indent] — a doc comment above a
/// field, say. The first goes where the caller puts it.
String _indented(String text, String indent) =>
    text.split('\n').join('\n$indent');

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
/// An [element] of several lines — a field under its doc comment — or one the
/// line has no room for opens a one-line group up, a parameter to a line. A
/// `///` spliced in after `int? a, ` reads as a remark on `a`.
///
/// Throws [FrxRefusal] for a list with an `[optional]` group: Dart allows that
/// or a named one, never both, so there is no place the parameter could go.
List<Edit> insertNamedParameter(
  FormalParameterList params,
  String element, {
  FormalParameter? before,
}) {
  final named = params.parameters.where((p) => p.isNamed).toList();
  final lines = _linesOf(params);
  final outer = _lineIndent(params.leftParenthesis, lines);
  final inner = '$outer  ';
  final manyLines = element.contains('\n');
  final group = manyLines
      ? '{\n$inner${_indented(element, inner)},\n$outer}'
      : '{$element}';
  if (named.isNotEmpty) {
    final anchor = before != null && before.isNamed ? before : null;
    final onOneLine = named.every((p) => _ownLineIndent(p) == null);
    if (onOneLine &&
        (manyLines || !_fits(params.rightDelimiter!, element, lines)) &&
        named.every((p) => _firstTokenOf(p).precedingComments == null)) {
      return _oneToALine(
        params,
        named,
        element,
        before: anchor,
        outer: outer,
        inner: inner,
      );
    }
    return [
      insertIntoList(
        elements: named,
        closer: params.rightDelimiter!,
        element: element,
        before: anchor,
      ),
    ];
  }
  if (params.parameters.any((p) => p.isOptionalPositional)) {
    throw FrxRefusal(
      '`${params.toSource()}` takes optional positional parameters, which '
      'Dart does not allow alongside named ones — add `$element` by hand',
    );
  }

  final last = params.parameters.lastOrNull;
  if (last == null) {
    return [Edit.insert(params.rightParenthesis.offset, group)];
  }
  // A comma may already follow it, and one after the group does not parse.
  final comma = last.endToken.next!;
  return [
    if (comma.lexeme == ',')
      Edit.insert(comma.end, ' $group')
    else
      Edit.insert(last.end, ', $group'),
  ];
}

/// The width a line of generated code is kept to — `dart format`'s default.
const _pageWidth = 80;

/// Whether the line [closer] is on has room for `, [element]` before it.
bool _fits(Token closer, String element, LineInfo lines) {
  var last = closer;
  while (last.next!.type != TokenType.EOF &&
      _sameLine(last, last.next!, lines)) {
    last = last.next!;
  }
  final end = lines.getLocation(last.end).columnNumber - 1;
  return end + ', '.length + element.length <= _pageWidth;
}

/// [params]' named group opened up, a parameter to a line, with [element] in
/// its place among them.
List<Edit> _oneToALine(
  FormalParameterList params,
  List<FormalParameter> named,
  String element, {
  required FormalParameter? before,
  required String outer,
  required String inner,
}) {
  final added = '\n$inner${_indented(element, inner)},';
  final last = named.last.endToken;
  final comma = last.next!.lexeme == ',' ? last.next! : null;
  return [
    for (final p in named)
      Edit.replace(
        _firstTokenOf(p).previous!.end,
        p.offset,
        '${identical(p, before) ? added : ''}\n$inner',
      ),
    Edit.replace(
      (comma ?? last).end,
      params.rightDelimiter!.offset,
      '${comma == null ? ',' : ''}${before == null ? added : ''}\n$outer',
    ),
  ];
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
  final before = _firstTokenOf(first).previous;
  if (after != null && after.lexeme == ',') {
    end = after.end;
  } else if (before != null && before.lexeme == ',') {
    start = before.offset;
  }

  // If nothing but whitespace precedes [start] and follows [end] on their
  // lines, the element stood alone — swallow that whole line, and a comment at
  // the end of it: left there, it becomes a remark on the element below. A
  // blank line goes too where there would be two: `dart format` puts one above
  // each parameter with a doc comment.
  final lineStart = indentationStart(source, start);
  final atLineStart = lineStart == 0 || source[lineStart - 1] == '\n';
  final lineEnd = _restOfLine(source, end);
  final atLineEnd =
      lineEnd >= source.length ||
      source[lineEnd] == '\n' ||
      source[lineEnd] == '\r';
  if (atLineStart && atLineEnd) {
    return _removeLines(source, start, end);
  }
  return Edit.replace(start, end, '');
}

/// Appends [member] to [body] — a class's, a mixin's or an extension type's —
/// as its last declaration, on lines of its own.
///
/// [member] is written unindented, lines joined by `\n`: a doc line and the
/// getter under it, say. Each line is indented one level; an empty one stays
/// empty.
///
/// Set apart by a blank line where the body does that — see [_wantsBlank]. A
/// leading blank line in [member] asks for one whatever the body does.
///
/// The `}` is not always on a line of its own — `mixin Selectors {}` — and
/// text written as if it were lands as `{  X get x;\n}`, which `--no-format`
/// then keeps. Where the `}` shares a line with what precedes it, the member
/// opens a new line after that and the `}` gets one of its own.
Edit appendMember(ClassBody body, String member) {
  final asked = member.startsWith('\n');
  final text = asked ? member.substring(1) : member;
  final apart = asked || _wantsBlank(body, text);
  final lines = text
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
  final lineInfo = _linesOf(body);
  final closeLine = lineInfo.getLocation(close.offset).lineNumber;
  final lineStart = lineInfo.getOffsetOfLine(closeLine - 1);
  // One is there already when a line stands empty above the `}`.
  final gap = closeLine - lineInfo.getLocation(before).lineNumber;
  final blank = apart && body.members.isNotEmpty && gap < 2 ? '\n' : '';
  return before <= lineStart
      ? Edit.insert(lineStart, '$blank$lines\n')
      : Edit.replace(before, close.offset, '\n$blank$lines\n');
}

/// Whether [member], appended to [body], is set apart by a blank line.
///
/// Always when it carries a doc comment, or when it or the member above has a
/// body in braces, which `dart format` insists on. Otherwise as the last two
/// members are: a run of one-line getters stays a run, and a facade that spaces
/// them stays spaced.
bool _wantsBlank(ClassBody body, String member) {
  if (body is! BlockClassBody || body.members.isEmpty) {
    return false;
  }
  final last = body.members.last;
  if (member.startsWith('///') ||
      member.endsWith('}') ||
      last.endToken.lexeme == '}') {
    return true;
  }
  if (body.members.length < 2) {
    return last.documentationComment != null;
  }
  final above = body.members[body.members.length - 2];
  final lines = _linesOf(body);
  return lines.getLocation(last.offset).lineNumber -
          lines.getLocation(above.end).lineNumber >
      1;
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
int directiveStart(Directive directive) => declarationStart(directive);

/// Where [node] itself begins — its annotations included, the doc comment
/// above it not.
int declarationStart(AnnotatedNode node) =>
    node.metadata.firstOrNull?.offset ??
    node.firstTokenAfterCommentAndMetadata.offset;

/// The edit that makes [doc] the comment above [node], or null when there is
/// no [doc] or it is there already.
///
/// Apart from an edit of [node] itself, which begins at [declarationStart]: a
/// retyped field lost the comment somebody had written above it, because a
/// node's own offset is its comment's.
Edit? docEdit(String source, AnnotatedNode node, String? doc) {
  if (doc == null) {
    return null;
  }
  final start = declarationStart(node);
  final indent = source.substring(indentationStart(source, start), start);
  final wanted = _indented(docComment(doc), indent);
  final standing = node.documentationComment?.offset ?? start;
  return source.substring(standing, start) == wanted
      ? null
      : Edit.replace(standing, start, wanted);
}

/// Where the last line of [node] stops being [node]'s: past any comment that
/// begins on that line.
///
/// What an insertion after a directive anchors on. At `end` the new line came
/// out between `import 'a.dart';` and its `// ignore: …`, and the comment then
/// annotated the import that arrived instead of the one it was written for.
int _endOfLastLine(AstNode node) => _endOfLine(node.endToken, _linesOf(node));

/// [_endOfLastLine], of a [token].
int _endOfLine(Token token, LineInfo lines) =>
    _commentsEndingLine(token, lines).lastOrNull?.end ?? token.end;

/// The comments after [token] that begin on its line.
List<Token> _commentsEndingLine(Token token, LineInfo lines) => [
  for (Token? c = token.next?.precedingComments; c != null; c = c.next)
    if (_sameLine(token, c, lines)) c,
];

/// Whether [b] begins on the line [a] ends on.
bool _sameLine(Token a, Token b, LineInfo lines) =>
    lines.getLocation(a.end).lineNumber ==
    lines.getLocation(b.offset).lineNumber;

/// Where the lines of the file [node] was parsed from begin.
LineInfo _linesOf(AstNode node) => (node.root as CompilationUnit).lineInfo;

/// Removes whole declarations — class members, or top-level ones — each with
/// its line, and the blank line that set it apart.
///
/// One blank line and not both. A member between two of them left two behind,
/// and the last one left one above the `}`: `dart format` tidied that, and with
/// `--no-format` nine edits in a row to one project's facade did nothing else.
///
/// For several at once and not one call apiece, for [removeListItems]' reason:
/// neighbours share the blank line between them, and two splices would each
/// claim it. A run of neighbours goes as one removal.
List<Edit> removeDeclarations(String source, Iterable<AstNode> nodes) {
  final sorted = {...nodes}.toList()
    ..sort((a, b) => a.offset.compareTo(b.offset));
  final edits = <Edit>[];
  for (var first = 0; first < sorted.length;) {
    var last = first;
    while (last + 1 < sorted.length &&
        source
            .substring(
              _restOfLine(source, sorted[last].end),
              indentationStart(source, sorted[last + 1].offset),
            )
            .trim()
            .isEmpty) {
      last++;
    }
    edits.add(_removeLines(source, sorted[first].offset, sorted[last].end));
    first = last + 1;
  }
  return edits;
}

/// [removeDeclarations], of one.
Edit removeDeclaration(String source, AstNode node) =>
    _removeLines(source, node.offset, node.end);

/// Removes what [from] to [to] covers with the rest of its lines, and one of
/// the blank lines beside it.
Edit _removeLines(String source, int from, int to) {
  var start = indentationStart(source, from);
  var end = _pastLineBreak(source, _restOfLine(source, to));
  final ownLines =
      (start == 0 || source[start - 1] == '\n') &&
      (end == source.length || source[end - 1] == '\n');
  if (!ownLines) {
    return Edit.replace(start, end, '');
  }

  final above = source.substring(0, start).trimRight();
  final below = source.substring(end).trimLeft();
  final afterBlank = _pastBlankLine(source, end);
  final beforeBlank = _beforeBlankLine(source, start);
  final opens = above.isEmpty || '{[('.contains(above[above.length - 1]);
  final closes = below.isEmpty || '}])'.contains(below[0]);
  if (afterBlank != end && (beforeBlank != start || opens)) {
    end = afterBlank;
  } else if (beforeBlank != start && closes) {
    start = beforeBlank;
  }
  return Edit.replace(start, end, '');
}

/// The offset past the blank line that begins at [at], or [at] when the line
/// there is not blank.
int _pastBlankLine(String source, int at) {
  final end = _pastSpaces(source, at);
  final next = _pastLineBreak(source, end);
  return next == end ? at : next;
}

/// The offset where the blank line ending at [at] begins, or [at] when the
/// line above is not blank.
int _beforeBlankLine(String source, int at) {
  if (at == 0 || source[at - 1] != '\n') {
    return at;
  }
  var end = at - 1;
  if (end > 0 && source[end - 1] == '\r') {
    end--;
  }
  final start = indentationStart(source, end);
  return start == 0 || source[start - 1] == '\n' ? start : at;
}

/// [at] moved past the spaces after it, and past a `//` comment if that is what
/// they lead to — a remark on what ends at [at], which goes when it does.
int _restOfLine(String source, int at) {
  final end = _pastSpaces(source, at);
  if (!source.startsWith('//', end)) {
    return end;
  }
  final newline = source.indexOf('\n', end);
  final lineEnd = newline < 0 ? source.length : newline;
  return source[lineEnd - 1] == '\r' ? lineEnd - 1 : lineEnd;
}

int _pastSpaces(String source, int at) {
  var end = at;
  while (end < source.length && (source[end] == ' ' || source[end] == '\t')) {
    end++;
  }
  return end;
}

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
      _endOfLastLine(section.last),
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
      : Edit.insert(_endOfLastLine(imports.last), "\n\nimport '$uri';");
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
    return Edit.insert(_endOfLastLine(leader), "\n\nimport '$uri';");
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
