/// What more than one verb needs.
library;

import 'dart:io';

import 'package:xtask/xtask.dart';

/// What [argv] prints, or null when it is not there or fails — for a question,
/// not for work. Work goes through [VerbContext.run], which streams.
Future<String?> outputOf(VerbContext context, List<String> argv) async {
  if (context.which(argv.first) == null) {
    return null;
  }
  final ran = await context.capture(argv, workingDirectory: '.');
  return ran.exitCode == ExitCode.success ? ran.stdout : null;
}

/// Human-readable size, the way `du -h` would put it.
String sizeOf(File f) {
  final bytes = f.lengthSync();
  if (bytes >= 1 << 20) {
    return '${(bytes / (1 << 20)).toStringAsFixed(1)}M';
  }
  if (bytes >= 1 << 10) {
    return '${(bytes / (1 << 10)).round()}K';
  }
  return '${bytes}B';
}
