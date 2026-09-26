/// The system programs an upgrade leans on — `tar` to unpack the release,
/// `chmod` to make it executable — and the one way they are run.
library;

import 'dart:io';

import 'upgrade_exception.dart';

/// `Process.runSync` with the one failure it does not report through its
/// result turned into one that is.
///
/// A binary that is absent throws `ProcessException`, and nothing above this
/// catches it: untranslated, a missing `tar` is an unhandled exception, a Dart
/// stack trace and exit 255 — the shape of a crash, for a condition the tool
/// understands perfectly well. [missing] is the sentence that says so.
///
/// A program that runs and fails is still the caller's to read, through the
/// result's exit code: what that failure means differs from tool to tool.
ProcessResult runTool(
  String executable,
  List<String> arguments, {
  required String missing,
}) {
  try {
    return Process.runSync(executable, arguments);
  } on ProcessException catch (e) {
    throw UpgradeException('$missing (${e.message}).');
  }
}
