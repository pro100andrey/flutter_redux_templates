/// Which folders under `redux/` `AppState` composes.
library;

import '../model/substate_artifact.dart';
import 'app_state_source.dart';

/// Whether `AppState` composes the substate folder [folder], by either of the
/// two ways it can: a field whose name spells the folder, or a field whose
/// declared type is the state class the folder's name spells.
///
/// Both, because each reader keys on a different one: the audit finds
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
