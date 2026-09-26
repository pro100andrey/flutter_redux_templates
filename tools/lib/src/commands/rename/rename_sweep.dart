import 'dart:io';

import 'package:path/path.dart' as p;

import '../../ast/ast_edit.dart';
import '../../ast/source_index.dart';
import '../../engine/changeset.dart';
import '../../engine/dart_process.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../writing_command.dart';
import 'rename_plan.dart';

/// One rewritten file: what it said, what it will say, and how many edits
/// that took.
typedef _Rewrite = ({String before, String after, int count});

/// [plan] as what `WritingCommand` carries out: its moves, plus its rewrite
/// applied to every non-generated `.dart` of the packages that can see the
/// renamed artifact — [FrxWorkspace.sourceFiles], lib and test trees alike.
///
/// Those packages exactly, read off the pubspecs
/// ([FrxWorkspace.packagesSeeing]). Not a fixed three: a project whose
/// `storage` depends on `business` to persist the state classes was left
/// importing the old files. Not all seven either: `http_client` cannot see a
/// page, and the route-path rule rewrote its `@GET('/home')` endpoints; nor
/// can `models` see `business`, and the slot rule renamed a model's own
/// `theme` field.
///
/// The preview, the guard, the apply and the codegen are the base's, as they
/// are for every other writing command; what is rename's own is the sweep that
/// finds the references, what it says about them, and the two steps a move
/// leaves behind — see [WritePlan.afterApply].
WritePlan writePlanOf(RenamePlan plan) {
  final repoRoot = plan.repoRoot;

  // Which files change, and how many edits in each. Off the parse tree —
  // see [RenameEdits] for what that replaced and why.
  //
  // Each file is read once, here: the text the edits were computed against is
  // the `before` the changeset carries, so reading it again for the plan
  // would only offer a chance for the two to differ.
  //
  // The tests are swept too. They import the moved files and read the renamed
  // field exactly as `lib/` does, and a rename that left `business/test`
  // naming `.connectivity` reported success over a package whose tests no
  // longer compiled.
  final repo = FrxWorkspace(Directory(repoRoot));
  final packages = repo.packagesSeeing({
    for (final path in plan.declaredIn)
      p.split(p.relative(path, from: repoRoot)).first,
  });
  final mayChange = _mayChange(plan);
  final edits = <String, _Rewrite>{};
  for (final f in repo.sourceFiles(packages: packages)) {
    final path = p.normalize(f.absolute.path);
    final unit = sourceIndex.unitIf(f, (source) => mayChange(path, source));
    if (unit == null) {
      continue;
    }
    final original = sourceIndex.sourceOf(f);
    final planned = plan.rename.of(unit, path: path);
    var content = applyEdits(original, planned);
    var count = planned.length;
    // What neither the tree nor a textual sweep can do, done by something
    // that knows what the text is *for*. A string literal must survive a
    // rename — a persistence key does — and the persistor's change log is a
    // string that *names a substate*, so the general rule is right and wrong
    // at the same time.
    if (plan.afterEdits case final afterEdits?) {
      final fixed = afterEdits(f.path, content);
      if (fixed != content) {
        content = fixed;
        count++;
      }
    }

    if (content != original) {
      edits[f.path] = (before: original, after: content, count: count);
    }
  }

  // Content edits are declared before the moves so they land while the paths
  // are still the old ones; the applier preserves that order (and runs the
  // deletes first, which is harmless here — a stale generated file is never
  // also an edit target). A stale file is planned only when it is really
  // there: a plan that lists a delete which cannot happen describes something
  // other than what it will do.
  final changes = Changeset([
    for (final e in edits.entries)
      EditFile(e.key, before: e.value.before, after: e.value.after),
    for (final m in plan.moves) MoveFile(from: m.from, path: m.to),
    for (final g in plan.staleGenerated)
      if (File(g).existsSync()) DeleteFile(g),
  ]);

  return WritePlan(
    changes: changes,
    header: 'Rename ${plan.what}',
    // The file list names every edit; this is what it cannot say — how much
    // of each file the rename rewrote.
    narrate: () {
      console.out.writeln('References (${edits.length} file(s)):');
      for (final e in edits.entries) {
        console.out.writeln('  ~ ${p.relative(e.key)}  (${e.value.count})');
      }
      console.out.writeln();
    },
    build: (_) => plan.build,
    closing: '✓ Renamed. Run `dart analyze` to confirm nothing dangles.',
    afterApply: () async {
      // Pruning an emptied directory stays here: whether a folder left behind
      // by a move is *meaningfully* empty is rename's question, not one a
      // generic applier can answer.
      for (final d in plan.emptiedDirs) {
        final dir = Directory(d);
        if (dir.existsSync() &&
            dir.listSync(recursive: true).whereType<File>().isEmpty) {
          dir.deleteSync(recursive: true);
        }
      }

      // A renamed import token can fall out of alphabetical order — re-sort
      // the directives in every package the sweep touched (scoped to that one
      // lint). A sort that fails is a warning with its output, not a failed
      // rename: the moves and edits are applied, and unsorted imports are a
      // lint, not a break.
      final touchedPackages = {
        for (final f in [...edits.keys, ...plan.moves.map((m) => m.to)])
          p.join(repoRoot, p.split(p.relative(f, from: repoRoot)).first),
      };
      for (final pkg in touchedPackages) {
        await _sortDirectives(pkg);
      }
    },
  );
}

/// Whether the file at a path can hold anything [plan] rewrites, judged on its
/// text — so a file that cannot is never parsed, on the preview as on the
/// apply.
///
/// Every rule the rename runs needs a word in the text to match: an old class
/// name, the slot's field, a literal it owns, or — for a URI to follow a move
/// — the moved file's basename, which is the last segment of any URI naming
/// it. The one exception is a file that moves itself, whose relative URIs are
/// rewritten for where it lands whatever they name.
bool Function(String path, String source) _mayChange(RenamePlan plan) {
  final moving = {for (final m in plan.moves) p.normalize(p.absolute(m.from))};
  final words = {
    ...plan.rename.identifiers.keys,
    ...plan.rename.literals.keys,
    ?plan.rename.field?.from,
    for (final m in plan.moves) p.basename(m.from),
  };
  return (path, source) => moving.contains(path) || words.any(source.contains);
}

/// `dart fix` of the one lint a renamed import can trip, in [pkg].
Future<void> _sortDirectives(String pkg) async {
  final ProcessResult res;
  try {
    res = await runDart([
      'fix',
      '--apply',
      '--code=directives_ordering',
    ], workingDirectory: pkg);
  } on ProcessException catch (e) {
    console.err.writeln(
      '⚠ imports in ${p.relative(pkg)} not re-sorted — ${couldNotStart(e)}.',
    );
    return;
  }
  if (res.exitCode != 0) {
    console.err.writeln(
      '⚠ dart fix could not re-sort the imports in ${p.relative(pkg)} '
      '(exit ${res.exitCode}):\n${'${res.stdout}${res.stderr}'.trim()}',
    );
  }
}
