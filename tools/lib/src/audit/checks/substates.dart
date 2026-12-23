import 'dart:io';

import 'package:path/path.dart' as p;

import '../../ast/positions.dart';
import '../../model/substate_artifact.dart';
import '../../redux/app_state_source.dart';
import '../../redux/composed_substates.dart';
import '../../util/generated_files.dart';
import '../../util/refusal.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';

/// Substates composed into `AppState` must have their state file + freezed
/// part; substate folders that aren't composed are orphans, and only the ones
/// holding nothing somebody wrote are `--fix`'s to remove.
void checkSubstates(FrxWorkspace repo, List<Finding> into) {
  final AppStateSource source;
  try {
    source = AppStateSource.of(repo);
  } on FrxRefusal {
    into.add(
      const Finding.warn('AppState not found — skipped substate checks.'),
    );
    return;
  }

  final substates = source.readSubstates();

  for (final s in substates) {
    // `wait`/framework fields have no substate folder — skip non-…State types.
    if (!s.isSubstate) {
      continue;
    }

    final stateFile = SubstateArtifact.parse(
      s.field,
    ).stateFile(source.reduxDir);
    if (!stateFile.existsSync()) {
      into.add(
        Finding.error(
          'AppState.${s.field} (${s.type}) has no '
          '${repo.rel(stateFile.path)}.',
          // The state file is missing; anchor on where the field is declared.
          file: source.file.path,
          at: positionIn(source.unit, s.offset),
        ),
      );
    } else if (!File(
      p.setExtension(stateFile.path, '.freezed.dart'),
    ).existsSync()) {
      into.add(
        Finding.error(
          '${repo.rel(stateFile.path)} — freezed part missing (run '
          'build_runner).',
          file: stateFile.path,
          fix: const BuildRunnerFix('business'),
        ),
      );
    }
  }

  // Every other folder under `redux/` is AppState's or nobody's, and only one
  // proved to be nobody's is an orphan — see [isComposed]. A folder AppState
  // still reaches is live wiring whatever is left inside it; what is missing
  // of it is the loop above's to report.
  for (final dir in repo.substateDirsIn()) {
    final base = p.basename(dir.path);
    if (isComposed(base, substates)) {
      continue;
    }

    final files = dir.listSync(recursive: true).whereType<File>().toList();
    final written = [
      for (final f in files)
        if (!isGenerated(f.path)) f,
    ];
    final stateFile = SubstateArtifact.stateFileIn(dir.parent, base);
    if (stateFile.existsSync()) {
      _reportUncomposed(base, stateFile.path, into);
    } else if (written.isEmpty) {
      _reportCarcass(base, files, into);
    } else {
      // Something somebody wrote is still in there. Report it and stop:
      // deleting it is exactly the decision an automatic fix must not make
      // for you, the way a placement fix would move a deliberately placed
      // file.
      into.add(
        Finding.warn(
          'redux/$base — no ${base}_state.dart, but ${written.length} '
          'file(s) remain: what a removed substate left behind.',
          file: written
              .firstWhere(
                (f) => f.path.endsWith('.dart'),
                orElse: () => written.first,
              )
              .path,
        ),
      );
    }
  }
}

/// A folder holding a state file that `AppState` does not compose.
///
/// Reported, never fixed. The state file and whatever sits beside it —
/// actions, a hand-written model — are somebody's work, and whether it is
/// dead or merely unwired is the one thing the audit cannot tell. Deleting it
/// is `remove`'s job, which previews first; wiring it back is the other
/// answer.
void _reportUncomposed(String base, String stateFile, List<Finding> into) {
  final artifact = substateNamed(base);
  into.add(
    Finding.warn(
      artifact == null
          ? 'redux/$base — holds a state file AppState does not compose, '
                'under a name frx cannot address: rename it, or delete it by '
                'hand.'
          : 'redux/$base — ${artifact.stateType} is not composed into '
                'AppState. Wire it back, or delete it deliberately with '
                '`frx remove $base --kind substate`.',
      file: stateFile,
    ),
  );
}

/// A folder under `redux/` shaped like a substate whose state file is gone,
/// holding nothing somebody wrote — no file at all, or only build_runner
/// output that no source will ever regenerate.
///
/// The state file is the only evidence that a folder is a substate, and both
/// readers keyed on it: the orphan check skipped such a folder, and `remove`
/// declines to delete one (its guard exists so a forced `--kind substate`
/// cannot nuke a sibling like `common/`). So the folder became unreportable
/// and undeletable at the same moment — a carcass. This is the audit's own
/// hole rather than a new surface: the scan already walks these directories,
/// and nothing else can say which empty folder is an artifact. A generic
/// empty-directory sweep is `find -type d -empty`, which is cheaper and would
/// fire on every scratch folder in the tree.
///
/// Git tracks no empty directory, so this never reaches CI. It is a standing
/// property of a working copy the way an orphaned watch is one of the machine
/// — and, unlike that one, a fact about the file tree, so it stays in
/// `--json` and the editor's re-audit on file events picks it up.
///
/// Nothing to lose, so `--fix` may take the whole branch. The scan reached
/// this folder by walking `redux/` through [FrxWorkspace.isSubstateDir], so
/// `common/`, `models/` and `services/` never arrive here — the guard `remove`
/// needs against a name it was *handed* has no counterpart here.
void _reportCarcass(String base, List<File> generated, List<Finding> into) {
  into.add(
    Finding.warn(
      generated.isEmpty
          ? 'redux/$base — an empty artifact folder: no ${base}_state.dart, '
                'and no file under it at all.'
          : 'redux/$base — no ${base}_state.dart, only build_runner output '
                '(${generated.length} file(s)) generated from one.',
      // Nothing of anybody's to anchor on: `--fix` removes it, but the
      // Problems panel cannot squiggle a directory, so no lightbulb offers it.
      fix: OrphanFix(base),
    ),
  );
}
