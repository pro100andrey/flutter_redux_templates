/// The process's own output, for a run whose reader may leave before its end.
///
/// `frx graph | head -1` closes the pipe after a line. Dart raises the next
/// write as an error on `stdout.done`, and with nobody listening there it
/// ended the process where it stood: a stack trace over a report, and a
/// command that writes left half done — `add-page` with its files on disk and
/// neither formatted nor in `docs/flows`.
///
/// Here and not in a command, because every one of them prints, and none can
/// know who is reading.
library;

import 'dart:async';
import 'dart:io';

import 'exit_codes.dart';

/// Runs [body] to its end whoever is reading, and returns the code to exit
/// with once what it said is out.
///
/// **A reader that left is not a failure**: it wanted no more, and the code
/// stays the command's own. Any other failure to write is one — a full disk
/// leaves half a file where `> graph.json` asked for a whole one.
Future<int> withOutput(Future<int> Function() body) async {
  Object? lost;
  void failed(Object error) {
    if (!_isClosedByReader(error)) {
      lost = error;
    }
  }

  // Listened to from the start: the error arrives while [body] is running.
  final broken = stdout.done.then<void>((_) {}, onError: failed);
  // What cannot be said on stderr cannot be said at all.
  stderr.done.ignore();

  final code = await body();

  // A flush after a failed write never completes, and [broken] never does
  // without one.
  await Future.any([
    stdout.flush().then<void>((_) {}, onError: failed),
    broken,
  ]);

  if (lost case final error?) {
    stderr.writeln('✗ The output could not be written: ${_reason(error)}.');
    return code == 0 ? exitFailure : code;
  }
  return code;
}

/// Whether [error] is the other end of a pipe having been closed: `EPIPE`, and
/// on Windows `ERROR_BROKEN_PIPE` or `ERROR_NO_DATA`.
bool _isClosedByReader(Object error) {
  final code = _osErrorOf(error)?.errorCode;
  return Platform.isWindows ? code == 109 || code == 232 : code == 32;
}

String _reason(Object error) => _osErrorOf(error)?.message ?? '$error';

OSError? _osErrorOf(Object error) => switch (error) {
  FileSystemException(:final osError) => osError,
  StdoutException(:final osError) => osError,
  _ => null,
};
