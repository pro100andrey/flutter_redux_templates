import 'dart:io';

import 'package:path/path.dart' as p;

import '../audit/checks/substates.dart';
import '../audit/finding.dart';
import '../engine/build_step.dart';
import '../engine/changeset.dart';
import '../engine/write_path.dart';
import '../flow/flow_docs.dart';
import '../redux/app_state_source.dart';
import '../skills/skill_gen.dart';
import '../util/console.dart';
import '../util/generated_files.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';
import 'flow_docs_refresh.dart';
import 'remove/substate_removal.dart';
import 'wiring.dart';

/// What [repair] left to somebody else: the packages whose build it handed to
/// a live watch rather than ran, so their parts are pending, not missing.
typedef Repaired = ({Set<String> handedToWatch});

/// `frx doctor --fix`: the remediations the audit's findings carry, applied in
/// the one order that is safe.
///
/// What to check lives in the audit; how to say it lives in the command; this
/// is how to repair it. [skillGen] is what a [SkillsFix] brings the tree up
/// to.
///
/// Each remedy stands alone: one that refuses — a folder that turned out to
/// hold somebody's file, a build whose `dart` cannot start — says so and the
/// rest still run, and so does the re-check after them.
Future<Repaired> repair(
  FrxWorkspace repo,
  List<Fix> fixes, {
  required SkillGen skillGen,
}) async {
  // Sorted into remedy groups by one exhaustive switch. Exhaustive is the
  // point: a fourth [Fix] stops compiling here, rather than being counted
  // among the remediations above and then silently never applied.
  final buildRunner = <String>{};
  final orphans = <String>{};
  var flowDocs = false;
  var skills = false;
  for (final fix in fixes) {
    switch (fix) {
      case BuildRunnerFix(:final package):
        buildRunner.add(package);
      case OrphanFix(:final folder):
        orphans.add(folder);
      case FlowDocsFix():
        flowDocs = true;
      case SkillsFix():
        skills = true;
    }
  }

  // The order between groups is load-bearing, so it is spelled out rather
  // than left to the order findings happen to arrive in.
  //
  // Regenerate missing parts first, once per affected package — while every
  // source still exists. Removing an orphan first would delete a `business`
  // source that a dependent package's (`app`) build_runner tracks, and an
  // incremental build can't drop a deleted input from a package it doesn't
  // write to (it throws InvalidOutputException).
  //
  // Through [runBuild], so a live watch is handed the build rather than asked
  // to exit by a second build_runner: the audit is the one command a
  // developer runs *because* something looks stale, often with the watch
  // that will regenerate it still running.
  final handedToWatch = <String>{};
  for (final pkg in buildRunner) {
    await _isolated('build_runner in $pkg', () async {
      final built = await runBuild(
        BuildStep.build(
          p.join(repo.root.path, pkg),
          nextHint: 'regenerate the missing parts',
        ),
        enabled: true,
      );
      if (built.handedToWatch) {
        handedToWatch.add(pkg);
      }
      if (built.code != 0) {
        // The reason, not only the code: a dart that could not start and a
        // build that failed both exit non-zero, and only the message says
        // which one to go and fix.
        final reason =
            built.error ?? 'build_runner failed in $pkg (exit ${built.code})';
        console.err.writeln('⚠ $reason.');
      }
    });
  }

  // Then remove orphan folders — ones AppState does not compose, holding
  // nothing anybody wrote. Nothing is regenerated afterwards: an orphan isn't
  // in AppState, so deleting it leaves no generated part stale.
  for (final folder in orphans) {
    await _isolated(
      'redux/$folder${p.separator}',
      () => _removeOrphan(repo, folder),
    );
  }

  // Last: the docs describe the code, so regenerate them only once the code
  // has stopped moving — an orphan removed above must not survive in a flow.
  if (flowDocs) {
    await _isolated('docs/flows', () async => _regenerateFlowDocs(repo));
  }

  // Last, and independent of everything above: the skills are a function of
  // the CLI, not of the tree, so nothing another remedy does can change what
  // they should say.
  if (skills) {
    await _isolated(
      repo.rel(repo.claudeSkills.path),
      () => _regenerateSkills(repo, skillGen),
    );
  }
  return (handedToWatch: handedToWatch);
}

/// Runs one remedy so that its refusal is its own: said, and not the end of
/// the repair.
///
/// A refusal thrown out of [repair] used to skip every remedy after it and
/// the re-check too, so one folder frx could not name left the rest of the
/// findings standing and the report they would have had unprinted.
Future<void> _isolated(String what, Future<void> Function() remedy) async {
  try {
    await remedy();
  } on FrxRefusal catch (e) {
    console.err.writeln('  ⚠ $what not repaired — ${e.message}');
  } on ApplyFailure catch (e) {
    console.err.writeln('  ⚠ $what not repaired — ${e.message}');
  }
}

/// Deletes an orphan substate folder and unwires what still names it outside
/// `AppState` — its line in the change log, its block in the facade.
///
/// The audit offers this only for a folder it has proved is nobody's, and
/// both halves of that proof are asked again here, at the moment of deleting:
/// a stale report, or a caller handing in a folder of its own, must not strip
/// a slot `AppState` composes or delete a file somebody wrote. Either is
/// refused, never guessed past.
Future<void> _removeOrphan(FrxWorkspace repo, String folder) async {
  final appState = AppStateSource.of(repo);
  // The raw folder name the audit reported is the path (it is the actual
  // basename on disk). The folder is this repair's own rather than
  // `remove`'s: a carcass has no state file, and `remove` deletes a folder
  // only when it holds one.
  final dir = Directory(p.join(appState.reduxDir.path, folder));
  if (!dir.existsSync()) {
    return;
  }
  if (isComposed(folder, appState.readSubstates())) {
    throw const FrxRefusal(
      'AppState still composes it, so it is not an orphan.',
    );
  }
  final written = [
    for (final f in dir.listSync(recursive: true).whereType<File>())
      if (!isGenerated(f.path)) repo.rel(f.path),
  ];
  if (written.isNotEmpty) {
    throw FrxRefusal(
      'it holds ${written.join(', ')}, which somebody wrote, and deleting '
      'that is not a fix to make for them.',
    );
  }

  // The casings are derived only for the unwiring, and a name that spells
  // none (`_scratch`, `2fa`) has nothing wired by it to take: the folder
  // alone goes. The `AppState` half finds nothing either — not being in
  // `AppState` is what was just proved.
  final unwiring = switch (substateNamed(folder)) {
    final artifact? => substateUnwiring(repo, appState, artifact),
    null => const <Wiring>[],
  };

  // Through [apply], not a bare `Process.run('dart', ['format', …])`: that
  // hand-rolled copy dropped the `.dart` filter and the failure warning
  // [formatFiles] exists to carry, and skipped the docs refresh a removed
  // substate can invalidate.
  //
  // [apply] and not the writing-command tail either, and deliberately: the
  // audit is not a writing command. It reports, and repairs only when asked;
  // it has no plan to print, no overwrite guard, no `--diff`, and its own
  // exit codes. What it wants is exactly the engine — the journal that makes
  // a failed repair leave the tree as it was, the formatting, the docs
  // refresh — and that is what [apply] is. What it was *also* doing by hand
  // is the change construction, which is [OutcomeAsChange].
  await apply(
    Changeset([DeleteDirectory(dir.path), ...unwiring.edits]),
    format: true,
    refresh: flowDocsRefresh(repo),
  );
  console.out.writeln('  ✓ removed orphan redux/$folder${p.separator}');
  // What else it took, said: an edit to the facade or the change log is
  // somebody's file changing, and a bare "removed" hid it.
  for (final w in unwiring) {
    if (!w.outcome.unchanged) {
      console.out.writeln('    ${w.heading} ${w.outcome.changes.join(', ')}');
    }
  }
}

/// The same changeset `frx update-skills` previews, applied.
Future<void> _regenerateSkills(FrxWorkspace repo, SkillGen gen) async {
  final changes = gen.changesIn(repo);
  if (changes.isEmpty) {
    return;
  }
  final applied = await apply(Changeset(changes), format: false);
  final removed = applied.removed.isEmpty
      ? ''
      : ', ${applied.removed.length} removed';
  console.out.writeln(
    '  ✓ ${applied.written.length} skill file(s) written$removed.',
  );
}

/// Rewrites `docs/flows/` from the current sources.
void _regenerateFlowDocs(FrxWorkspace repo) {
  for (final change in FlowDocs(repo).write()) {
    console.out.writeln(
      '  ✓ ${change.kind == DocDriftKind.orphan ? 'removed' : 'wrote'} '
      '${change.relative}',
    );
  }
}
