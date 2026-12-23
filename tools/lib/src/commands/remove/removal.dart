/// What a `remove` of any kind hands back: its plan, and what it takes away
/// that the sweep for leftovers cannot read off the plan's changes.
library;

import '../../ast/declarations.dart';
import '../../ast/field_rename.dart';
import '../../model/substate_artifact.dart';
import '../../redux/selector_accessors.dart';
import '../../redux/selectors_source.dart';
import '../writing_command.dart';

/// A member a removal takes off a substate, which the rest of the app reaches
/// through the slot: `logIn.tags`, `SelectLogIn(state).tags`.
class RemovedMember {
  /// A field of [owner]'s state class — read through the slot, and written
  /// too: `copyWith.logIn(tags: …)`, `logIn.copyWith(tags: …)`,
  /// `LogInState(tags: …)`.
  const RemovedMember.field(this.owner, this.name) : isField = true;

  /// A getter or accessor of [owner]'s facade, which is only ever read. A
  /// `tags:` handed to a copy of the slice writes the state's field, which a
  /// selector's removal leaves where it is.
  const RemovedMember.getter(this.owner, this.name) : isField = false;

  final SubstateArtifact owner;
  final String name;
  final bool isField;
}

/// What one `remove` does, and what it takes away that its changes do not
/// show on their own.
///
/// A deleted file says what it declared, so that is read off [plan]'s changes.
/// A member spliced out of a state class or the facade is not: the file is
/// still there, one getter shorter, and only the removal that spliced it knows
/// which one. The same goes for a slot dropped from `AppState`.
class Removal {
  const Removal(this.plan, {this.members = const [], this.slots = const []});

  final WritePlan plan;
  final List<RemovedMember> members;

  /// The `AppState` fields taken away, each as the [FieldRename] that finds
  /// where the rest of the app reads it.
  final List<FieldRename> slots;
}

/// The accessors [owner]'s facade derives from its getter [getter] — a
/// table's `byId`, indexing `table` — as members a reader of them reads.
///
/// A removal of the getter takes them with it (`SelectorsSource` does), so a
/// connector calling `tasks.byId(id)` stops compiling as surely as one reading
/// `tasks.table`, and was never named.
List<RemovedMember> derivedAccessorsGoing(
  SelectorsSource selectors,
  SubstateArtifact owner,
  String getter,
) {
  if (!selectors.exists) {
    return const [];
  }
  final ext = extensionTypeNamed(selectors.unit, owner.selectorType);
  return [
    if (ext != null)
      for (final m in derivedAccessorsOf(ext, getter))
        RemovedMember.getter(owner, m.name.lexeme),
  ];
}
