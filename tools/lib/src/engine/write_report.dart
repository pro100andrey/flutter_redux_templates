/// What a write says about itself — the plan a human reads and the result a
/// machine parses, **one format in two states**.
///
/// Eight reading commands emitted machine output and no writing command did,
/// which is backwards for an agent: reading source is something an agent
/// already does well, while writing five wired edits across two packages is
/// what it does badly.
///
/// There is no second format for results. The `--json` flag emits the
/// changeset; with `--dry-run` it is marked not applied, without it, applied.
/// That only works because `apply` is atomic — the result *is* the plan plus a
/// marker, so a partial state has no shape to describe. Terraform needs two
/// objects because its applies go partial; this one will not.
///
/// **Compatibility is additive-only, with no version number.** Fields are never
/// removed or repurposed, and a consumer must ignore fields it does not
/// recognise. The rule is the binding part — a version number with no stated
/// rule is decoration, as the Dart analyzer's own undocumented format version
/// demonstrates.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/paths.dart';
import 'build_step.dart';
import 'changeset.dart';
import 'diff.dart';

/// What a `build_runner` step did, for the result of the command that triggered
/// it.
///
/// `handedToWatch` is the field that had to live here rather than in the audit.
/// Around a live watch a command stands down and hands the build over, and an
/// agent needs to know that at the moment it acts rather than when it audits
/// later. It is the rule *machine output describes the file tree* deciding a
/// case: the tree is what the format is about, so a process fact belongs to the
/// result of the command it affected, not to a later report about the project.
typedef BuildReport = ({
  /// Package root the build would run in.
  String package,

  /// The shell command that does it, for a consumer that has to run it itself.
  String command,

  /// Whether frx ran it here.
  bool ran,

  /// Whether a running watch was left to do it instead.
  bool handedToWatch,

  /// The watch's pid, when one was found by process scan.
  int? watchPid,

  /// Whether the build was asked for and did not succeed — it could not start,
  /// or it exited non-zero. The write before it stands either way.
  bool failed,

  /// Why, in a sentence; null when it has not failed.
  String? error,
});

/// The build step as a planned result: named, with nothing done to it yet.
///
/// The planned and carried-out states are one shape, so a plan names the step
/// it would run and reports every event field as not having happened.
BuildReport plannedBuild(BuildStep step) => (
  package: step.packageRoot,
  command: buildCommandLine(step),
  ran: false,
  handedToWatch: false,
  watchPid: null,
  failed: false,
  error: null,
);

/// The operation [c] amounts to, by the name the machine write format emits.
///
/// The one place a verb is decided, so a plan, a `--json` result and a batch's
/// combined report cannot disagree about what happened. `create` vs
/// `overwrite` is read off the disk at call time, so a plan printed before
/// applying tells the truth about what it is about to replace.
String operationOf(Change c) => switch (c) {
  WriteFile() => File(c.path).existsSync() ? 'overwrite' : 'create',
  EditFile() => 'edit',
  DeleteFile() => 'delete',
  DeleteDirectory() => 'delete-directory',
  MoveFile() => 'move',
};

/// A changeset frozen into what is said about it: the plan's lines, its diff,
/// and the machine write format.
///
/// Snapshotted **before** the changeset is applied, which is not an
/// optimisation: a [WriteFile]'s operation is `create` or `overwrite` depending
/// on what the disk holds, and its diff is against that same content. Read
/// afterwards, every creation would report itself as an overwrite of itself
/// with an empty diff — and the claim that the planned and applied states share
/// one shape would be false.
///
/// What is frozen is the text a diff is made of, not the diff: the diffs are
/// computed when something asks for them, which a plan without `--diff` or
/// `--json` never does.
class WriteReport {
  WriteReport._(this._command, this._changes, this.warnings);

  /// Freezes [plan] as the result [command] will emit, applied or not.
  ///
  /// [relativeTo] is the repo root, used only for the diff headers — a unified
  /// diff names its file the way the tool that produced it always has, while a
  /// change's `path` is the absolute address every other `--json` producer in
  /// this CLI hands the editor. [warnings] are the command's own, carried as
  /// they are.
  factory WriteReport.of(
    Changeset plan, {
    required String command,
    String? relativeTo,
    List<String> warnings = const [],
  }) => WriteReport._(command, [
    for (final c in plan.changes) _Frozen.of(c, relativeTo),
  ], warnings);

  /// Merges [parts] into one result, in written order — what a batch emits.
  ///
  /// A batch is one changeset as far as a consumer is concerned: it applied
  /// completely or not at all, so describing it as several results would
  /// suggest a partial state the transaction has made impossible. Its
  /// warnings are every intent's, in the same order.
  factory WriteReport.batch(String command, Iterable<WriteReport> parts) =>
      WriteReport._(
        command,
        [for (final p in parts) ...p._changes],
        [for (final p in parts) ...p.warnings],
      );

  final String _command;
  final List<_Frozen> _changes;

  /// What the command warned about — see `WritePlan.warnings`.
  final List<String> warnings;

  /// The plan, one `  <verb>  <path>` line per change, paths relative to
  /// [from].
  ///
  /// The one rendering of a plan: a single command prints it before applying,
  /// and `batch` prints it from the reports its intents handed over, where all
  /// the transaction itself holds is flat lists of paths with no operation on
  /// them.
  ///
  /// A change one of the [blocked] collisions stands in the way of says so at
  /// the end of its line, so a preview shows what the run would refuse.
  String human({String? from, List<Collision> blocked = const []}) {
    final out = StringBuffer();
    for (final c in _changes) {
      final why = [for (final b in blocked) ?c.blockedBy(b)];
      out.writeln(
        why.isEmpty ? c.line(from) : '${c.line(from)}  ✗ ${why.join(', ')}',
      );
    }
    return out.toString();
  }

  /// A unified diff of every textual change, paths relative to [from].
  ///
  /// A [WriteFile] diffs against what the disk held when this was frozen
  /// (nothing, for a new file), an [EditFile] against the `before` it carries.
  /// Deletes and moves contribute nothing — there is no textual change to show.
  String diff({String? from}) => _changes.map((c) => c.diff(from)).join();

  /// The JSON line to print. [applied] is the whole difference between the
  /// planned and the carried-out result.
  String render({required bool applied, BuildReport? build}) => jsonEncode({
    'command': _command,
    'applied': applied,
    'changes': [for (final c in _changes) c.toJson()],
    // Always present, like `watchPid`: a field that appeared only when there
    // was something to say would make the shape depend on the outcome.
    'warnings': warnings,
    if (build != null)
      'build': {
        'package': build.package,
        'command': build.command,
        // The three that describe an **event**. A plan has had no event, so it
        // reports them as not-yet-happened rather than predicting them — do not
        // read a planned `handedToWatch: false` as "no watch is running".
        'ran': build.ran,
        'handedToWatch': build.handedToWatch,
        // Always present, null when no watch was found. Emitting it only when a
        // watch existed made the *field set* depend on what was running, which
        // breaks the one thing this format promises: the same shape in both
        // states.
        'watchPid': build.watchPid,
        // Event fields too, and always present for the same reason: a build
        // that fails after the write is reported here, over an applied
        // changeset, with the exit code saying so as well.
        'failed': build.failed,
        'error': build.error,
      },
  });
}

/// One change as it stood before it was applied.
class _Frozen {
  const _Frozen({
    required this.op,
    required this.path,
    required this.root,
    this.from,
    this.text,
  });

  factory _Frozen.of(Change c, String? root) {
    final op = operationOf(c);
    return _Frozen(
      op: op,
      path: c.path,
      root: root,
      from: c is MoveFile ? c.from : null,
      text: switch (c) {
        // An overwrite is read now, while the disk still holds what it
        // replaces.
        WriteFile() => (
          before: op == 'overwrite' ? _textOf(File(c.path)) : '',
          after: c.content,
        ),
        EditFile() => (before: c.before, after: c.after),
        DeleteFile() || DeleteDirectory() || MoveFile() => null,
      },
    );
  }

  /// [file]'s content as text, or null when it is not UTF-8 or cannot be
  /// read.
  ///
  /// Null rather than a throw: what is being replaced is the reader's to see
  /// when it can be shown, and never a reason for `--force` to fail — a target
  /// that could not be read as text crashed the run it was supposed to be
  /// overwritten by.
  static String? _textOf(File file) {
    try {
      return file.readAsStringSync();
    } on FileSystemException {
      return null;
    }
  }

  /// An [operationOf] verb.
  final String op;
  final String path;

  /// A move's source.
  final String? from;

  /// The two texts a diff is made of, for a write or an edit. A null
  /// `before` is content that could not be read as text.
  final ({String? before, String after})? text;

  /// What the machine diff's header names [path] relative to.
  final String? root;

  /// `  <verb>  <path>`, two spaces, unaligned — the shape the scaffolders have
  /// always printed. A `move` names its source too, and a `delete-directory`
  /// prints as a delete with a trailing separator.
  /// What [b] says about this change, or null when it is about another.
  String? blockedBy(Collision b) => switch (b) {
    (path: final at, missing: false) when at == path =>
      op == 'move' ? 'destination already exists' : 'already exists',
    (path: final at, missing: true) when at == from => 'source does not exist',
    _ => null,
  };

  String line(String? base) {
    final where = p.relative(path, from: base);
    return switch (op) {
      'move' => '  move  ${p.relative(from!, from: base)} → $where',
      'delete-directory' => '  delete  $where${p.separator}',
      _ => '  $op  $where',
    };
  }

  String diff(String? base) {
    // A diff header is a format rather than an address: `git apply` and every
    // viewer read `a/app/lib/x.dart`, never `a/app\lib\x.dart`.
    final name = posixPath(p.relative(path, from: base));
    return switch (text) {
      (:final String before, :final after) => unifiedDiff(
        before,
        after,
        path: name,
      ),
      // What git says of a side it cannot show as lines.
      (before: null, after: _) => 'Binary files a/$name and b/$name differ\n',
      null => '',
    };
  }

  /// Its address, its operation, and — where there is text to show — a
  /// unified diff.
  ///
  /// A diff rather than file contents, which would make the payload two source
  /// files large per file touched. A delete and a move carry none: the
  /// operation and the path already say the whole of what happens, and
  /// rendering a removal as an all-minus diff is the whole-file payload under
  /// another name.
  Map<String, Object?> toJson() => {
    'op': op,
    'path': path,
    'from': ?from,
    if (text != null) 'diff': diff(root),
  };
}
