/// The audit of the persistor's change log against what `AppState` composes.
library;

import '../../ast/positions.dart';
import '../../redux/app_state_source.dart';
import '../../redux/store_source.dart';
import '../../util/refusal.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';

/// The persistor's change log must name the substates `AppState` composes.
///
/// One line per field, feeding the `Δ connectivity, logIn` the action logger
/// prints.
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
