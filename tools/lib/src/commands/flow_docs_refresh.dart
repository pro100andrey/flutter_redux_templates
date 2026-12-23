import '../engine/write_path.dart';
import '../flow/flow_docs.dart';
import '../util/console.dart';
import '../util/version.dart';
import '../workspace/frx_workspace.dart';

/// Regenerates `docs/flows/` in [repo] after a write changed what it describes
/// — the [Refresh] every write settles with.
///
/// The export is a pure function of the sources the command just edited, so
/// leaving it stale would make `frx doctor` report drift that frx itself caused
/// — and make you run a second command to undo it. Same category as
/// `dart format`: normalize the derived artifact where it was derived.
/// `frx doctor` stays the safety net for the drift frx cannot observe: a
/// connector edited by hand.
///
/// Handed to the engine from here because reading behaviour out of the wiring
/// is the flow tier's, which sits above the engine that applies a changeset.
///
/// Silent no-op when the repo has not opted in (no `docs/flows/` directory) or
/// when nothing changed. A failure here is a warning, not an error: the command
/// itself already succeeded, and doctor will report the stale docs.
///
/// Not run by a frx other than the one `.frxrc` pins: the write it settles is
/// right whichever version made it, but the documents would be rewritten the
/// way this version words them, and back again on the next machine.
///
/// `report` off — a `--json` run — moves the ✓ line to stderr: stdout is the
/// changeset a consumer parses, and this line printed ahead of it made every
/// apply in a repo with `docs/flows/` unparseable. Stderr, not silence: the
/// line is true, and the editor shows stderr whatever it does with stdout.
Refresh flowDocsRefresh(FrxWorkspace repo) => ({required report}) {
  final docs = FlowDocs(repo);
  if (!docs.enabled) {
    return;
  }
  if (repo.config.isPinnedElsewhere(frxVersion)) {
    console.err.writeln(
      '⚠ docs/flows not refreshed: this is frx $frxVersion, and .frxrc pins '
      'the project to ${repo.config.frx}',
    );
    return;
  }

  try {
    final changed = docs.write();
    if (changed.isEmpty) {
      return;
    }

    (report ? console.out : console.err).writeln(
      '  ✓ docs/flows refreshed (${changed.length} file(s))',
    );
  } on Object catch (e) {
    // e.g. no AppRouter to read — doctor reports that on its own.
    console.err.writeln('⚠ could not refresh docs/flows: $e');
  }
};
