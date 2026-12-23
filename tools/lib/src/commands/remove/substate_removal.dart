import 'package:path/path.dart' as p;

import '../../engine/build_step.dart';
import '../../engine/changeset.dart';
import '../../model/substate_artifact.dart';
import '../../redux/app_state_source.dart';
import '../../redux/selectors_source.dart';
import '../../redux/store_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../wiring.dart';
import '../writing_command.dart';
import 'removal.dart';

/// `remove --kind substate`: the folder, and the three facades that composed
/// it — the inverse of `add-substate`.
///
/// A substate is *wired*: it is found by what the project declares (an
/// `AppState` field) and removing one is mostly an unwiring job.
Removal removeSubstate(
  Casing name,
  AppStateSource appState,
  FrxWorkspace repo,
) {
  final a = SubstateArtifact(name);
  final substateDir = a.dir(appState.reduxDir);
  // Guard: only delete the folder if it really holds this substate's state
  // model, so a forced `--kind substate` can never nuke a sibling folder
  // (`common/`, `services/`) that happens to share the name.
  final canDeleteFolder = a.stateFile(appState.reduxDir).existsSync();
  final wiring = substateUnwiring(repo, appState, a);
  final slots = [
    for (final s in appState.readSubstates())
      if (s.field == a.field && s.isSubstate)
        SubstateArtifact.parse(s.field).slot(),
  ];

  return Removal(
    slots: slots,
    WritePlan(
      changes: Changeset([
        if (canDeleteFolder) DeleteDirectory(substateDir.path),
        ...wiring.edits,
      ]),
      header:
          'Remove substate "${name.pascal}"  '
          '(field: ${a.field}, type: ${a.stateType})',
      narrate: () {
        if (!canDeleteFolder) {
          console.out.writeln(
            '  • ${p.relative(substateDir.path)} — no '
            '${name.snake}_state.dart, '
            'left in place',
          );
        }
        // One blank line before the blocks, because what precedes them is a
        // note about a file rather than nothing. The blocks space themselves.
        console.out.writeln();
        wiring.narrate();
      },
      closing:
          '✓ Removed substate "${name.pascal}".\n'
          '  Note: code elsewhere that dispatched its actions or read its '
          'selectors now dangles — run `frx doctor` / `dart analyze`.',
      // A substate lives entirely in `business`, so its deleted files (and
      // their freezed parts) are in the same package build_runner writes to —
      // incremental build handles the deletion fine.
      build: (_) => BuildStep.build(
        FrxWorkspace.packageRootOf(appState.file.path),
        nextHint: 'regenerate AppState (its freezed part)',
      ),
    ),
  );
}

/// What composed substate [a], taken apart: its `AppState` field, its line in
/// the persistor's change log, and its `Select<Pascal>` block in the facade.
///
/// Shared by `remove` and by `doctor --fix`'s orphan repair, which is the
/// same job on a substate whose `AppState` field is already gone — that
/// wiring then says so and edits nothing, and the other two still come out.
List<Wiring> substateUnwiring(
  FrxWorkspace repo,
  AppStateSource appState,
  SubstateArtifact a,
) {
  final selectors = SelectorsSource.beside(appState.file);
  // The persistor's change log, when the project kept it. Matched on either
  // half, so a line left labelled with the old name after a rename goes too.
  final store = StoreSource.of(repo);

  return [
    Wiring.of(
      'AppState',
      appState.file,
      appState.unwireSubstate(field: a.field, importPath: a.stateImportPath),
      skipped: 'field "${a.field}" not present — nothing to unwire.',
      way: .unwired,
    ),
    if (store.changed() != null)
      Wiring.of(
        'Store',
        store.file,
        store.unwire(field: a.field),
        skipped: 'change log does not list "${a.field}" — nothing to unwire.',
        way: .unwired,
      ),
    if (selectors.exists)
      Wiring.of(
        'Selectors',
        selectors.file,
        selectors.unwire(
          field: a.field,
          pascal: a.name.pascal,
          snake: a.name.snake,
        ),
        skipped: '${a.selectorType} absent — nothing to unwire.',
        way: .unwired,
      ),
  ];
}
