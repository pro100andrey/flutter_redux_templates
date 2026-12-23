/// Reading and parsing a Dart file, in one place.
///
/// Parsing is the dear part of reading a file, and parsed wherever it is
/// needed the cost lands where it is felt: `frx graph` would parse an action
/// file four times, `frx doctor` the router three times while walking
/// `app/lib`, `ui/lib` and `business/lib` twice apiece. The editor re-runs the
/// audit on filesystem events, so that is paid while somebody is typing.
/// Text that is not a file on disk has [parseText].
///
/// The reader tier — flow, graph, routing, redux — and the audit both read
/// through it.
///
/// ## Strictness is a policy, not a per-call-site accident
///
/// The tier is currently split between parsing that throws on a diagnostic and
/// parsing that does not, with no rule saying which applies where. The rule:
///
/// - A file frx is about to **edit** must parse cleanly — `snapshotToEdit`,
///   the one way an editor reads the file it splices into. Every edit in this
///   codebase is a character-offset splice computed against a tree, and
///   offsets taken from a tree built out of broken source do not describe the
///   file they will be applied to.
/// - A file frx is only **reading to report on** must not — `unitFor`. One
///   unparseable file in somebody's repo must not take the whole audit down,
///   and a recovered tree still answers most of what a check asks.
///
/// ## An index is a snapshot
///
/// Text, tree, listing and "is it there" are each asked of the disk once, and
/// the answer holds for as long as the index does. A read of the project asks
/// the same few files hundreds of times — one import is resolved by every file
/// that writes it — and answered from the disk each time, `frx graph` made
/// forty thousand system calls about seventeen hundred files, and allocated
/// each file's text again for every check that looked at it.
///
/// So an index must not outlive the read that made it, and nothing may write
/// Dart inside its scope: a command *plans* in one ([inSourceIndex]) and writes
/// after it is closed, and each intent of a batch opens its own. There is no
/// invalidation to get wrong. Checking a file for change by its modification
/// time was tried, and a same-length rewrite inside one timestamp tick served
/// the stale tree about half the time.
library;

import 'dart:async';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/diagnostic/diagnostic.dart';
import 'package:path/path.dart' as p;

import '../util/generated_files.dart';
import '../util/refusal.dart';

/// One run's worth of parsed Dart.
class SourceIndex {
  SourceIndex();

  final _units = <String, _Entry>{};
  final _listings = <String, List<FileSystemEntity>>{};
  final _existing = <String, bool>{};
  final _keys = <String, String>{};

  /// [path] in the one spelling this index files things under.
  ///
  /// `p.canonicalize`, once per spelling: it splits and rejoins the path, and
  /// was a tenth of a graph read by itself.
  String keyOf(String path) => _keys[path] ??= p.canonicalize(path);

  /// Whether there is a file at [path].
  bool exists(String path) => _existing[path] ??=
      _units.containsKey(keyOf(path)) || File(path).existsSync();

  /// How many times a file was actually parsed.
  ///
  /// Exposed because "parsed once" and "not parsed at all on a pre-filter miss"
  /// are the two properties this module exists for, and a property nothing can
  /// observe is a property nothing can hold it to.
  int get parses => _parseCounts.values.fold(0, (a, b) => a + b);

  /// How many times [file] in particular was parsed.
  ///
  /// The total alone cannot see the duplication this module was built to end:
  /// a reader that regressed to parsing a file itself would make the total go
  /// *down*, not up. Only the per-file count says "once".
  int parsesOf(File file) => _parseCounts[keyOf(file.path)] ?? 0;

  final _parseCounts = <String, int>{};

  /// How many times [dir] was actually walked, however it was asked for.
  ///
  /// The listing half of the same property: "the audit walks app, ui and
  /// business once apiece" is not observable from parse counts, because a
  /// second walk of an unchanged tree adds no parses at all. Per directory,
  /// because a listing is keyed by its flags too: the same directory listed
  /// two ways is two walks, which a total cannot tell from two directories
  /// listed once each.
  int walksOf(Directory dir) => _walkCounts[keyOf(dir.path)] ?? 0;

  final _walkCounts = <String, int>{};

  /// The tree for [file].
  ///
  /// Tolerant: a file with syntax errors yields the analyzer's recovered tree
  /// rather than throwing. See the strictness rule on [SourceIndex].
  CompilationUnit unitFor(File file) => _entry(file, parse: true).unit!;

  /// The text and tree of [file], from one read, for a caller about to
  /// compute edit offsets against them.
  ///
  /// A pair because a splice needs one: its offsets are read off the `unit`
  /// and land in the `source`, and that only holds when both came from the
  /// same bytes. Outside a scope [sourceOf] followed by [unitFor] is two reads,
  /// and a save from an editor between them hands back a tree for text the
  /// caller does not hold — an edit spliced at the wrong offsets, silently.
  ///
  /// Throws [FrxRefusal] when the file does not parse cleanly, naming it and
  /// the first syntax error — the convention the runner renders as
  /// `✗ <message>` and exits 70 by, because "the file you asked me to edit
  /// does not compile" is the user's problem to fix, not a crash.
  Snapshot snapshotToEdit(File file) {
    final entry = _entry(file, parse: true);
    if (entry.firstError case final error?) {
      throw FrxRefusal(
        '${p.relative(file.path)} does not parse ($error). frx edits by '
        'splicing at offsets read off the parse tree, and a tree recovered '
        'from broken source does not describe the file — fix the syntax error '
        'first.',
      );
    }
    return (source: entry.source, unit: entry.unit!);
  }

  /// The tree for [file], or null when [wanted] rejects its text.
  ///
  /// The cheap half of every sweep in this codebase: parsing every file to find
  /// the handful that could match is what makes an audit something you avoid
  /// running. On a miss the file is read and **not** parsed.
  ///
  /// A predicate rather than a list of needles, because the real filters are
  /// not all the same shape: the placement rules want `extension` *and*
  /// `Select`, or `@RoutePage`. A caller that needs to know *which* matched
  /// should ask [sourceOf] and then [unitFor] — the same two lookups, without a
  /// closure that has to run for the answer to be right.
  CompilationUnit? unitIf(File file, bool Function(String source) wanted) {
    final entry = _entry(file, parse: false);
    if (!wanted(entry.source)) {
      return null;
    }
    return _entry(file, parse: true).unit!;
  }

  /// The source of [file].
  String sourceOf(File file) => _entry(file, parse: false).source;

  /// The files whose tree the analyzer recovered from broken source, sorted.
  ///
  /// The index is the only module that can say: tolerance is its policy, and
  /// [unitFor] hands a recovered tree back looking exactly like a clean one. So
  /// every answer built from one is a guess presented as a fact — a graph node
  /// for a class the analyzer inferred, an audit that found no `@RoutePage` in
  /// a file whose annotation it could not read.
  ///
  /// Only what this run actually parsed: a sweep that pre-filters on text
  /// ([unitIf]) never parses a file it rejected, and a file nothing read is a
  /// file nothing claimed anything about.
  List<File> get recovered => [
    for (final entry in _units.entries)
      if (entry.value.hasErrors) File(entry.value.path),
  ]..sort((a, b) => a.path.compareTo(b.path));

  /// Dart files under [dir].
  ///
  /// Generated output is excluded by default: it is nobody's decision, and it
  /// is the bulk of what a recursive listing returns. The carcass check is the
  /// one caller that wants it — what a removed substate left behind is exactly
  /// the generated file nothing regenerates.
  List<File> filesUnder(
    Directory dir, {
    bool recursive = true,
    bool includeGenerated = false,
  }) {
    final key =
        'f${recursive ? 'r' : ''}${includeGenerated ? 'g' : ''}:'
        '${keyOf(dir.path)}';
    return _listing(dir, key, recursive, (e) {
      if (e is! File || !e.path.endsWith('.dart')) {
        return false;
      }

      if (e.path.contains('.dart_tool')) {
        return false;
      }

      return includeGenerated || !isGenerated(e.path);
    }).cast<File>();
  }

  /// Immediate subdirectories of [dir] — the substate folders under `redux/`,
  /// and the like.
  List<Directory> directoriesIn(Directory dir) => _listing(
    dir,
    'd:${keyOf(dir.path)}',
    false,
    (e) => e is Directory,
  ).cast<Directory>();

  List<FileSystemEntity> _listing(
    Directory dir,
    String key,
    bool recursive,
    bool Function(FileSystemEntity) keep,
  ) {
    final cached = _listings[key];
    if (cached != null) {
      return cached;
    }
    // A directory that is not there is not cached: `docs/flows/` is opt-in, and
    // a run that creates it must see it.
    if (!dir.existsSync()) {
      return const [];
    }
    // Sorted: a listing feeds node order in `frx graph` and section order in
    // the docs export, and `listSync` promises no order at all — so the same
    // tree produced a different file on a different filesystem.
    _walkCounts.update(
      keyOf(dir.path),
      (n) => n + 1,
      ifAbsent: () => 1,
    );
    return _listings[key] = [
      for (final e in dir.listSync(recursive: recursive))
        if (keep(e)) e,
    ]..sort((a, b) => a.path.compareTo(b.path));
  }

  _Entry _entry(File file, {required bool parse}) {
    final key = keyOf(file.path);
    final read = _units[key] ??= _Entry(
      path: file.path,
      source: file.readAsStringSync(),
    );
    if (!parse || read.unit != null) {
      return read;
    }
    final source = read.source;

    final parsed = parseString(content: source, throwIfDiagnostics: false);
    _parseCounts.update(key, (n) => n + 1, ifAbsent: () => 1);
    // Errors only. The parser also warns about doc-comment directives it
    // cannot pair — a `{@template}` closed on another declaration, an
    // `{@inheritDoc}` dartdoc does not know — and a file carrying one compiles
    // and parses to an exact tree. Counted as broken, it was refused to every
    // editor and listed by the audit as not parsing.
    final error = parsed.errors
        .where((e) => e.severity == Severity.error)
        .firstOrNull;
    final at = error == null ? null : parsed.lineInfo.getLocation(error.offset);
    return _units[key] = _Entry(
      path: read.path,
      source: source,
      unit: parsed.unit,
      firstError: error == null
          ? null
          : '${at!.lineNumber}:${at.columnNumber}: ${error.message}',
    );
  }
}

/// A file's text and the tree parsed from exactly that text.
typedef Snapshot = ({String source, CompilationUnit unit});

/// The tree of [source] — text in hand rather than a file the index caches —
/// recovered past any syntax error instead of thrown on.
///
/// The one spelling of "parse text, tolerate errors" outside the index: a
/// string an editor is midway through rewriting, a template's output, a
/// library read for its exported names. None is worth caching, and none is
/// where strictness belongs — a file frx edits was already read clean through
/// [SourceIndex.snapshotToEdit], and what an editor re-parses is its own text.
CompilationUnit parseText(String source) =>
    parseString(content: source, throwIfDiagnostics: false).unit;

const _zoneKey = #frxSourceIndex;

/// The index in scope, or a throwaway when there is none.
///
/// Held in a zone rather than a mutable global, for the reason `console` gives
/// for the same choice: `dart test` runs a suite's cases on one isolate, so a
/// global is shared state between them. A process-global was tried and is the
/// wrong shape twice over — a listing is a snapshot of a directory, and
/// `frx batch` writes between intents.
///
/// Outside a scope every lookup gets a fresh index and therefore no caching.
/// That is the safe default: a caller that has not said how long its snapshot
/// is good for does not get one.
SourceIndex get sourceIndex =>
    (Zone.current[_zoneKey] as SourceIndex?) ?? SourceIndex();

/// Runs [body] against [index].
R withSourceIndex<R>(SourceIndex index, R Function() body) =>
    runZoned(body, zoneValues: {_zoneKey: index});

/// Runs [body] against a fresh index, unless one is already in scope.
///
/// What a top-level read wraps itself in. Nesting defers to the outer scope, so
/// a graph read that runs a route-map read inside it is one snapshot, not two.
R inSourceIndex<R>(R Function() body) => Zone.current[_zoneKey] != null
    ? body()
    : withSourceIndex(SourceIndex(), body);

class _Entry {
  _Entry({
    required this.path,
    required this.source,
    this.unit,
    this.firstError,
  });

  /// The path the file was asked for by, not the canonical key it is filed
  /// under: what is reported reads as the caller wrote it, where the key on
  /// Windows is the same path in lower case.
  final String path;

  final String source;

  /// Null when the file has been read but deliberately not parsed — the
  /// pre-filter's whole point.
  final CompilationUnit? unit;

  /// The first syntax error, as `line:column: message`; null for a file that
  /// parsed cleanly, or was not parsed at all.
  final String? firstError;

  bool get hasErrors => firstError != null;
}
