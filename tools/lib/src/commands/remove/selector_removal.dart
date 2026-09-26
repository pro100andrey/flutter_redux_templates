import 'package:path/path.dart' as p;

import '../../engine/changeset.dart';
import '../../graph/graph_model.dart';
import '../../model/substate_artifact.dart';
import '../../redux/selectors_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../substate_target.dart';
import '../wiring.dart';
import '../writing_command.dart';
import 'leftovers.dart';

/// `remove --kind selector`: one computed getter on the facade — the inverse
/// of `add-selector`.
///
/// **The other half of a pair that only had one.** `add-selector` writes a
/// getter into `Select<Pascal>`; nothing took one out. `selectors.dart` is
/// under the placement guard, so the way out was a hand edit to a file frx
/// complains about being hand-edited — and the splice already existed, used
/// by the field path, which removes the getter it wrote alongside a field.
///
/// **Addressed as `SelectTheme.isWaiting` or as `isWaiting --state theme`.**
/// The dotted form is what `graph` prints and what `doctor` names, so it can
/// be pasted; the bare form matches how `add-selector` takes it. Asked for
/// rather than detected, for `--kind field`'s reason: a getter is named in
/// camel case, which is also a substate's own spelling.
mixin SelectorRemoval on WritingCommand {
  /// The plan for the getter named by [raw], the positional argument as typed.
  ///
  /// The raw argument, not `requireName`: the address `graph` and `doctor`
  /// print is `SelectTheme.isWaiting`, and the name validator rejects the dot.
  /// Pasting what the tool just told you is the case worth supporting.
  Removal removeSelector(
    FrxWorkspace repo,
    String raw, {
    required String? state,
  }) {
    // The graph's own id for the node, `selector:SelectTheme.isWaiting`, is
    // the address too: it is what `graph` lists an orphan selector as.
    final address = raw.startsWith(_graphPrefix)
        ? raw.substring(_graphPrefix.length)
        : raw;
    if (address.isEmpty) {
      refuse('Which selector? Pass `SelectTheme.isWaiting`.');
    }
    final dotted = address.contains('.');
    final String getter;
    try {
      getter = dotted ? address.split('.').last : Casing.parse(address).camel;
    } on FormatException catch (e) {
      usageException('Invalid selector "$raw": ${e.message}');
    }
    // The owner, carried from what names it rather than read back off the
    // facade's Pascal type, which does not say where its words break.
    final owner = dotted
        ? SubstateArtifact.withSelectorType(
            address.split('.').first,
            repo.substateDirs(),
          )
        : SubstateArtifact(
            requireSubstate(
              state ??
                  refuse(
                    'Which selector? Pass the facade — `frx remove '
                    'SelectTheme.$getter --kind selector` — or name the '
                    'substate '
                    'with `--state`.',
                  ),
            ),
          );
    final selectorType = dotted
        ? address.split('.').first
        : owner!.selectorType;

    final selectors = SelectorsSource(repo.selectorsFile);
    if (!selectors.exists) {
      refuse('No ${p.relative(repo.selectorsFile.path)} to remove from.');
    }

    // Read before the splice, for the reason the field path reads its
    // declaration first: afterwards there is nothing left to ask.
    final readers = [
      for (final member in selectors.readersOf(
        selectorType: selectorType,
        getterName: getter,
      ))
        '$selectorType.$member',
    ];
    if (readers.isNotEmpty) {
      refuse(
        '"$selectorType.$getter" is still read by ${readers.join(', ')} — '
        'removing it would leave '
        '${readers.length == 1 ? 'that member' : 'those members'} naming a '
        'declaration that is gone.\n'
        '  A selector body is yours to edit by hand; rewrite '
        '${readers.length == 1 ? 'it' : 'them'} and run this again.',
      );
    }

    // Read before the splice too: which accessors go with the getter.
    final accessors = owner == null
        ? const <RemovedMember>[]
        : derivedAccessorsGoing(selectors, owner, getter);
    final unwired = selectors.removeSelector(
      selectorType: selectorType,
      getterName: getter,
    );
    if (unwired.changes.isEmpty) {
      refuse(
        '$selectorType has no "$getter" getter '
        '(${p.relative(repo.selectorsFile.path)}) — see `frx graph` for what '
        'the facade declares.',
      );
    }

    final wiring = [
      Wiring.of('Selectors', selectors.file, unwired, way: WiringWay.unwired),
    ];

    return Removal(
      WritePlan(
        changes: Changeset(wiring.edits),
        header: 'Remove selector "$selectorType.$getter"',
        narrate: () {
          console.out.writeln();
          wiring.narrate();
        },
      ),
      // Outside the facade a reader is somebody's connector, and frx does not
      // rewrite those. Named in the preview rather than refused: unlike a
      // reader inside the file being spliced, this one is in a file the guard
      // leaves alone, so it is a thing to go fix, not a reason the removal
      // cannot be described.
      members: [
        if (owner != null) RemovedMember.getter(owner, getter),
        ...accessors,
      ],
    );
  }
}

/// How `graph` prefixes a selector's node id — see [NodeId.selector].
final _graphPrefix = '${NodeKind.selector.name}:';
