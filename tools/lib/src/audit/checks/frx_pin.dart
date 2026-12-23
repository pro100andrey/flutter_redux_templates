import '../../upgrade/version_order.dart';
import '../../util/version.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';

/// `.frxrc`'s `"frx"` names a version, and this is not it.
///
/// An error, because the audit is not whole: what frx generates is left
/// unchecked for the length of the mismatch (see `Check.comparesOwnOutput`),
/// and a green exit would claim it had been.
///
/// Silent for a project that pins nothing.
void checkFrxPin(FrxWorkspace repo, List<Finding> into) {
  final config = repo.config;
  if (!config.isPinnedElsewhere(frxVersion)) {
    return;
  }

  final pinned = config.frx!;
  // Which side moved decides which command helps. Raising the pin is offered
  // only to the newer frx: from the older one it would be a downgrade of
  // everybody else.
  final remedy = compareVersions(frxVersion, pinned) < 0
      ? 'run `frx upgrade --version $pinned`.'
      : 'run `frx upgrade --version $pinned`, or move the project to '
            '$frxVersion: change the pin, then `frx doctor --fix`.';
  into.add(
    Finding.error(
      'this is frx $frxVersion, and .frxrc pins the project to $pinned. '
      'docs/flows and .claude/skills were not checked — $remedy',
      file: config.path,
    ),
  );
}
