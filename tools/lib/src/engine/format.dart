/// Running `dart format` over what a write touched, keeping the lines of an
/// edited file that the write did not.
library;

import 'dart:convert';
import 'dart:io';

import '../util/console.dart';
import 'dart_process.dart';
import 'format_edited.dart';

/// Runs `dart format` on the `.dart` files among [written] (when [enabled]).
///
/// Non-`.dart` paths are skipped: a moved asset (`notes.txt`, …) in the set
/// would otherwise fail the whole batch. A format failure is a warning, not a
/// hard error — the files are already written correctly, just not tidied —
/// and that includes a `dart` that cannot be started at all.
///
/// The files go to as many `dart format` runs as it takes to keep each one's
/// command line within what Windows accepts ([DartTool.batches]); elsewhere
/// that is one run.
///
/// [edited] is what the files that were here before held, by path: in those
/// the formatter's changes stay where the edit is — see
/// [formattedWhereEdited] — and everywhere else the lines are as they were.
Future<void> formatFiles(
  Iterable<String> written, {
  required bool enabled,
  Map<String, String> edited = const {},
}) async {
  if (!enabled) {
    return;
  }

  final dart = {...written.where((f) => f.endsWith('.dart'))}.toList();
  if (dart.isEmpty) {
    return;
  }
  final asEdited = {
    for (final path in dart)
      if (edited.containsKey(path)) path: File(path).readAsStringSync(),
  };

  for (final run in dartTool.batches(const ['format'], dart)) {
    final ProcessResult res;
    try {
      res = await runDart(['format', ...run]);
    } on ProcessException catch (e) {
      // The next run would fail the same way; one warning says it.
      console.err.writeln(
        '⚠ dart format skipped — ${couldNotStart(e)}. The files are written, '
        'just not formatted.',
      );
      return;
    }
    if (res.exitCode != 0) {
      console.err.writeln('⚠ dart format failed:\n${res.stderr}');
    }
  }

  await Future.wait([
    for (final MapEntry(key: path, value: text) in asEdited.entries)
      _keepOthersLines(path, before: edited[path]!, edited: text),
  ]);
}

/// Puts back what `dart format` changed in the file at [path] beyond the edit
/// that took it from [before] to [edited].
///
/// The formatter is asked what it makes of [before] only when it changed
/// anything at all, which after an edit laid out like its neighbours it
/// usually has not.
Future<void> _keepOthersLines(
  String path, {
  required String before,
  required String edited,
}) async {
  final file = File(path);
  final formatted = file.readAsStringSync();
  if (formatted == edited) {
    return;
  }
  final formattedBefore = await _formatted(before, path: path);
  if (formattedBefore == null) {
    return;
  }
  final kept = formattedWhereEdited(
    before: before,
    formattedBefore: formattedBefore,
    edited: edited,
    formatted: formatted,
  );
  if (kept != formatted) {
    file.writeAsStringSync(kept);
  }
}

/// [source] as `dart format` lays out the file at [path] — its page width, its
/// language version — or null when it cannot.
Future<String?> _formatted(String source, {required String path}) async {
  final Process process;
  try {
    process = await startDart(['format', '--stdin-name', path]);
  } on ProcessException {
    return null;
  }
  final out = process.stdout.transform(utf8.decoder).join();
  final done = process.stderr.drain<void>();
  try {
    process.stdin.add(utf8.encode(source));
    await process.stdin.close();
  } on IOException {
    // It exited without reading; its exit code says so below.
  }
  final text = await out;
  await done;
  return await process.exitCode == 0 ? text : null;
}
