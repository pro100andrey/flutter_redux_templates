// The repository's task runner: `package:xtask` plus this project's verbs.
//
// The tasks are data, in ../xtask.yaml. A verb is what the file cannot say: a
// version bump across six files, a VS Code profile looked up in the editor's
// own storage. They live in xtask/, by what they serve.
//
// Under bin/ because `dart run :xtask` reaches bin/xtask.dart and nothing else.
// `dart install .` does not put it on PATH: `executables:` in pubspec.yaml
// names `frx` alone.
import 'dart:io';

import 'package:xtask/xtask.dart';

import 'xtask/extension.dart';
import 'xtask/release.dart';

Future<void> main(List<String> args) async {
  // Assigned, not discarded: `runXtask` answers with the exit code, and a
  // caller that throws it away reports success for every outcome.
  exitCode = await runXtask(
    args,
    verbs: {
      'cli-verify': cliVerify,
      'dist': dist,
      'version': version,
      'pack-template': packTemplate,
      'install-ext': installExt,
      'profiles': profiles,
      'uninstall': uninstall,
    },
  );
}
