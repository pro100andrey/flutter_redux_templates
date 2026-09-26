import 'package:path/path.dart' as p;

import '../../ast/workspace_uri.dart';
import '../../engine/changeset.dart';
import '../../model/artifact_files.dart';
import '../../model/artifact_name.dart';
import '../../model/removable_artifact.dart';
import '../../model/substate_artifact.dart';
import '../../redux/selectors_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../wiring.dart';
import '../writing_command.dart';
import 'leftovers.dart';

/// `remove` for the kinds whose `add-*` wired nothing central — action, model,
/// widget, connector, service: the plan that deletes [a]'s set.
///
/// They are file sets in known places, found on disk, and removing one is
/// about deleting the whole set: a widget's preview in the mirror tree, a
/// service's dispatcher beside it, a model's `.freezed.dart`. That set is the
/// reason `remove` grew. Across six traced builds the agent reached for raw
/// `rm` sixty-odd times — for actions, models and connectors it could not ask
/// `remove` for — and `rm` deletes the file it was given and leaves the rest
/// of the set behind.
///
/// One of the five wires one thing after all: `add-action -k waiting` puts an
/// `isWaiting` getter keyed on the action's type into the facade, and a
/// removal that left it there left `selectors.dart` naming a type that was
/// gone — frx's own wiring, broken by frx's own command, with a note to go
/// run the audit. The getter goes with the action, and the import it needed.
Removal removeFiles(RemovableArtifact a, FrxWorkspace repo) {
  final facade = a.kind == .action ? _unwireWaiting(repo, a) : null;
  return Removal(
    WritePlan(
      changes: Changeset([
        for (final f in a.files) DeleteFile(f),
        for (final d in a.directories) DeleteDirectory(d),
        ?facade?.wiring.edit,
      ]),
      header: a.header,
      narrate: facade == null
          ? null
          : () {
              console.out.writeln();
              facade.wiring.narrate();
              // A getter kept is said whether or not another went: the
              // wiring prints its note only when it changed nothing, and a
              // kept getter beside a removed one went unnamed.
              if (facade.kept case final kept?
                  when !facade.wiring.outcome.unchanged) {
                console.out.writeln('  • $kept');
              }
              console.out.writeln();
            },
      closing: [
        '✓ Removed ${a.kind.flag} "${a.className}".',
        if (a.dangles != null) '  Note: ${a.dangles}.',
      ].join('\n'),
    ),
    members: facade?.members ?? const [],
  );
}

/// The facade's getters keyed on the action [a] deletes, taken out — with the
/// import of the action file they were the last user of — or null when the
/// facade has none.
///
/// Keyed on *that* action, which the class name alone does not say: two
/// substates each have a `LoadAction`, and removing the plain one took the
/// other's waiting getter and its import. The facade names the action it
/// waits on through an import, so a getter is this action's only when the
/// facade imports this action's file.
///
/// A getter another facade member still reads stays, and is named: the
/// sibling is somebody's own code, which frx does not rewrite, and the action
/// is what was asked for — refusing it over the reader would refuse the whole
/// command over the half `add-action` volunteered. The facade, still naming
/// the deleted action's type, is then a leftover like any other.
({Wiring wiring, String? kept, List<RemovedMember> members})? _unwireWaiting(
  FrxWorkspace repo,
  RemovableArtifact a,
) {
  final selectors = SelectorsSource(repo.selectorsFile);
  if (!selectors.exists || !_imports(repo, selectors, a.files.single)) {
    return null;
  }
  final keyed = selectors.waitingReadersOf(a.className);
  if (keyed.isEmpty) {
    return null;
  }
  final keptNames = <String>[];
  final removable = <({String selectorType, String getterName})>[];
  for (final getter in keyed) {
    if (selectors
        .readersOf(
          selectorType: getter.selectorType,
          getterName: getter.getterName,
        )
        .isNotEmpty) {
      keptNames.add('${getter.selectorType}.${getter.getterName}');
    } else {
      removable.add(getter);
    }
  }
  final kept = keptNames.isEmpty
      ? null
      : '${keptNames.join(', ')} kept — another member of the facade reads '
            '${keptNames.length == 1 ? 'it' : 'them'}.';
  final unwired = selectors.removeSelectors(removable);
  final substates = repo.substateDirs();
  return (
    wiring: Wiring.of(
      'Selectors',
      selectors.file,
      unwired,
      skipped: kept,
      way: WiringWay.unwired,
    ),
    kept: kept,
    // Outside the facade a reader is somebody's connector, named rather than
    // rewritten — the same courtesy `remove --kind selector` extends.
    members: [
      if (unwired.found)
        for (final g in removable)
          if (SubstateArtifact.withSelectorType(g.selectorType, substates)
              case final owner?)
            RemovedMember.getter(owner, g.getterName),
    ],
  );
}

/// Whether [selectors] imports [file].
bool _imports(FrxWorkspace repo, SelectorsSource selectors, String file) {
  final from = p.normalize(selectors.file.absolute.path);
  final target = p.normalize(p.absolute(file));
  final packages = repo.packageLibs();
  return directivesIn(selectors.content).any(
    (d) => workspaceTarget(d.uri, from: from, packages: packages) == target,
  );
}

/// The "nothing of this kind here" message, told in terms of where it looked.
/// A bare "not found" leaves the user unable to tell a typo from a wrong
/// `--kind`, which is the mistake this command's kind list makes easy.
///
/// Where it looked is where the resolver looked — the same stems, the same
/// files — not the name re-derived: `ArchiveTaskAction` was reported as a
/// missing `archive_task_action_action.dart`, a file nothing had looked for.
String notFound(
  FrxWorkspace repo,
  RemovableKind kind,
  Casing name,
  String? state,
) => switch (kind) {
  .action =>
    'No action "${name.pascal}" under '
        '${state == null ? 'any substate' : 'substate "$state"'} '
        '(looked for ${ArtifactName.actionStem(name).snake}_action.dart in '
        'redux/*/actions/).',
  .model =>
    'No model or enum "${name.pascal}" — '
        '${repo.rel(modelFile(repo, name))} does not exist.',
  .widget =>
    'No widget "${name.pascal}" — no ${name.snake}.dart in any ui/lib '
        'widget folder.',
  .connector =>
    'No connector "${name.pascal}" — '
        '${repo.rel(connectorFile(repo, name))} does not exist.',
  .service =>
    'No service "${name.pascal}" — '
        '${repo.rel(serviceDir(repo, name).path)}${p.separator} does not '
        'exist.',
};
