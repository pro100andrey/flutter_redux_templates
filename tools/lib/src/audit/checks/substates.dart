import 'dart:io';

import 'package:path/path.dart' as p;

import '../../ast/positions.dart';
import '../../model/substate_artifact.dart';
import '../../redux/app_state_source.dart';
import '../../redux/store_source.dart';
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

/// Whether `AppState` composes the substate folder [folder], by either of the
/// two ways it can: a field whose name spells the folder, or a field whose
/// declared type is the state class the folder's name spells.
///
/// Both, because each reader keys on a different one: [checkSubstates] finds
/// a field's folder by the field's *name*, and a state class kept under a
/// field named otherwise is composed by its *type*. Either way the folder is
/// live, and unwiring "its" field by name would strip a slot the app reads.
///
/// Asked by the audit before it calls a folder an orphan and by `--fix`
/// before it removes one, so the two cannot disagree about which is live.
bool isComposed(String folder, List<Substate> substates) {
  final expected = substateNamed(folder);
  for (final s in substates) {
    if (!s.isSubstate) {
      continue;
    }
    if (substateNamed(s.field)?.folder == folder ||
        (expected != null && s.type == expected.stateType)) {
      return true;
    }
  }
  return false;
}

/// The substate [name] spells, or null when it spells none: a folder called
/// `_scratch` or `2fa` is walked like any other, and has no casing to derive.
SubstateArtifact? substateNamed(String name) {
  try {
    return SubstateArtifact.parse(name);
  } on FormatException {
    return null;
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

/// The persistor's change log must name the substates `AppState` composes.
///
/// One line per field, feeding the `Δ connectivity, logIn` the action logger
/// prints. frx wired the `AppState` field and the selectors facade and did not
/// know this list existed, so a substate added by frx was invisible to the
/// trace from the moment it was created, and a renamed one kept printing its
/// old name.
///
/// **Warnings, never errors.** Nothing crashes; what breaks is the answer the
/// log gives the person reading it. And the block belongs to the project — one
/// that trimmed it on purpose is not wrong, it is just no longer complete.
///
/// **Silent for a project that has no such block**, the way the docs export is:
/// there is nothing to be out of step with.
void checkChangeLog(FrxWorkspace repo, List<Finding> into) {
  final store = StoreSource.of(repo);
  if (store.ambiguous) {
    // Said rather than guessed at. Picking one by position is a coin flip that
    // loses silently: the wrong list gets the entry, and every real substate is
    // then reported missing from it.
    into.add(
      Finding.warn(
        '${repo.rel(store.file.path)} has more than one list shaped like the '
        'change log, so frx cannot tell which one it is — neither wires it nor '
        'checks it.',
        file: store.file.path,
      ),
    );
    return;
  }
  final entries = store.changed();
  if (entries == null) {
    return;
  }

  final AppStateSource appState;
  try {
    appState = AppStateSource.of(repo);
  } on FrxRefusal {
    // `checkSubstates` has already said AppState is missing; saying it twice
    // tells the reader nothing and buries the finding that matters.
    return;
  }
  final substates = {
    for (final s in appState.readSubstates())
      if (s.isSubstate) s.field,
  };

  for (final entry in entries) {
    final at = positionIn(store.unit, entry.node.offset);
    if (!entry.agrees) {
      // States what the line does, not why. A rename that moved the field and
      // left the string is how it usually happens, but the block belongs to the
      // project and `relabel` is careful to leave a deliberate label alone —
      // the audit should not accuse where the editor defers.
      into.add(
        Finding.warn(
          'the change log tests ${entry.field} and prints "${entry.label}", so '
          'the trace names something other than the field it watched.',
          file: store.file.path,
          at: at,
        ),
      );
    } else if (!substates.contains(entry.field)) {
      into.add(
        Finding.warn(
          'the change log names "${entry.label}", which AppState no longer '
          'composes.',
          file: store.file.path,
          at: at,
        ),
      );
    }
  }

  final listed = {for (final e in entries) e.field};
  for (final field in substates) {
    if (!listed.contains(field)) {
      into.add(
        Finding.warn(
          'AppState.$field is missing from the change log, so a change to it '
          'is not traced.',
          file: store.file.path,
        ),
      );
    }
  }
}
