import 'dart:io';

import 'package:path/path.dart' as p;

import '../model/substate_artifact.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import 'writing_command.dart';

/// A substate named on the command line, found by the file that makes it one.
///
/// `add-field`, `add-action --state` and `remove --kind field` all target a
/// slice, and all answer a misspelled one with the same sentence — written
/// once, because a sentence that names another command should be in one place.
/// The state file is the test rather than the folder: `redux/common/`,
/// `models/` and `services/` are folders beside the slices, and a check that
/// only asked whether the folder existed wrote a reducer into shared code.
extension SubstateTarget on WritingCommand {
  /// The `--state` value, as the substate name it has to be — refused as a
  /// usage error when it was not given.
  ///
  /// Parsed, not interpolated: `--state _shared` reached `Casing.parse` raw
  /// and threw a `FormatException` the runner does not map, so a bad flag
  /// value exited 255 with a stack trace where every other command exits 64
  /// with a sentence.
  Casing requireSubstate(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      usageException('--state <substate> is required.');
    }
    try {
      return Casing.parse(raw);
    } on FormatException catch (e) {
      usageException('Invalid --state "$raw": ${e.message}');
    }
  }

  /// The state file of [artifact] under [repo], or the refusal that says it is
  /// not there.
  ///
  /// Asked before anything reads the file. In `add-field` the `--force` check
  /// parses it, and it used to run first: `add-field <typo> x:int? --force`
  /// died with an unhandled `PathNotFoundException` and a stack trace, where
  /// the same typo without `--force` got the refusal two lines down. A guard
  /// that only holds for some flag combinations is not a guard.
  File requireStateFile(FrxWorkspace repo, SubstateArtifact artifact) {
    final stateFile = artifact.stateFile(repo.businessRedux);
    if (!stateFile.existsSync()) {
      final known = repo.substateDirs();
      refuse(
        'Substate "${artifact.name.snake}" has no '
        '${p.relative(stateFile.path)} — is the name right? '
        '${known.isEmpty ? '' : 'Substates here: ${known.join(', ')} '}'
        '(see `frx list-substates`).',
      );
    }
    return stateFile;
  }
}
