import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../ast/field_rename.dart';
import '../ast/relocation.dart';
import '../ast/rename_edits.dart';
import '../model/artifact_kind.dart';
import '../model/page_artifact.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../redux/store_source.dart';
import '../routing/routes_source.dart';
import '../util/casing.dart';
import '../util/exit_codes.dart';
import '../util/generated_files.dart';
import '../workspace/frx_workspace.dart';
import 'rename/rename_plan.dart';
import 'rename/rename_sweep.dart';
import 'target_resolver.dart';
import 'writing_command.dart';

/// Renames a substate or page — files, classes, and every wiring reference.
///
/// The mechanics are scoped: a fixed set of distinctive *identifier* renames
/// (`OldState` → `NewState`, `OldRoute` → `NewRoute`, …) is applied to whole
/// tokens across every source package's lib and test trees, the camel field
/// only where it names the `AppState` slot ([FieldRename]), and a URI only
/// when the file it names — or the file holding it — moves ([Relocation]).
/// Previews by default, applies with `--apply`, and `dart analyze` after is the
/// definitive check.
///
/// The two kinds decide a [RenamePlan] each, and `rename/rename_sweep.dart`
/// turns it into the plan the base carries out — the preview, the guard, the
/// apply and the codegen every writing command shares.
class RenameCommand extends WritingCommand {
  /// Destructive: it previews unless told to `--apply`. See
  /// [WriteFlags.destructive] for what that makes of `--force`.
  @override
  WriteFlags get flags => const WriteFlags.destructive(
    applies: 'the rename (move files + rewrite references)',
    diff: true,
    buildRunner: true,
  );

  /// The old name is looked up, whatever it is called; the new one is checked
  /// where it is read, as a name about to be written.
  @override
  bool get createsNames => false;

  @override
  void describeArgs(ArgParser parser) {
    parser.addOption(
      'kind',
      abbr: 'k',
      allowed: [for (final k in ArtifactKind.values) k.name],
      help: 'Force the target kind (default: auto-detect from what is wired).',
    );
  }

  @override
  String get name => 'rename';

  @override
  String get description =>
      'Rename a substate or page — files, classes, and all wiring references.';

  @override
  String get invocation =>
      'frx rename <old> <new> [--kind substate|page] --apply';

  @override
  List<String> get aliases => ['mv'];

  @override
  List<String> get positionals => const ['old', 'new'];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final oldName = requireCasing(results, 0);
    // The new name is written, into every place the old one was: a field, a
    // getter, a class.
    final newName = requireCasing(results, 1);
    requireWritable(newName, what: 'new name');
    if (oldName.snake == newName.snake) {
      usageException('Old and new names are the same.');
    }

    final resolver = TargetResolver.of(repo);
    final resolution = resolver.resolve(
      oldName,
      forced: switch (results['kind']) {
        final String kind => ArtifactKind.values.byName(kind),
        _ => null,
      },
    );
    if (!resolution.ok) {
      // The resolver decides which failure is the user's usage and which is
      // the project's shape; these are the two ways a command has of saying
      // each.
      if (resolution.code == exitUsage) {
        throw AmbiguousName(resolution.error!);
      }
      refuse(resolution.error!);
    }

    final appState = resolver.appState;
    final routes = resolver.routes;
    final kind = resolution.kind!;

    // Collision guard: the new name must not already exist in that role.
    // Matches any field (not just `…State` ones) so renaming onto a framework
    // field like `wait` is refused too.
    if (kind == .substate && appState != null) {
      final newField = SubstateArtifact(newName).field;
      if (appState.readSubstates().any((s) => s.field == newField)) {
        refuse('AppState already has a field "${newName.camel}".');
      }
    }
    if (kind == .page && routes != null) {
      final newRoute = PageArtifact(newName).routeType;
      if (routes.readRoutes().any((r) => r.routeType == newRoute)) {
        refuse('AppRouter already registers $newRoute.');
      }
    }

    // A forced `--kind` is not checked against the wiring, so the source it
    // needs may be the one that is missing — refused the way `remove` refuses
    // it, rather than dereferenced.
    final repoRoot = repo.root.path;
    return writePlanOf(
      kind == .substate
          ? _renameSubstate(
              oldName,
              newName,
              appState ??
                  refuse(
                    'Could not locate app_state.dart to rename a '
                    'substate.',
                  ),
              repoRoot,
            )
          : _renamePage(
              oldName,
              newName,
              routes ??
                  refuse('Could not locate app_router.dart to rename a page.'),
              repoRoot,
            ),
    );
  }

  // --- page ------------------------------------------------------------------

  RenamePlan _renamePage(
    Casing oldN,
    Casing newN,
    RoutesSource routes,
    String repoRoot,
  ) {
    final oldA = PageArtifact(oldN);
    final newA = PageArtifact(newN);
    final repo = FrxWorkspace(Directory(repoRoot));
    // The connector where the router finds it, renamed in the folder it is
    // in: one moved into `connectors/auth/` stays there under its new name.
    final oldConnector =
        routes.connectorFor(oldA, repo) ??
        oldA.connectorFile(routes.connectorsDir);
    final newConnector = newA.connectorFile(oldConnector.parent);
    // The page its connector imports, renamed in its folder likewise.
    final oldPage =
        routes.pageFor(oldA, repo) ?? oldA.pageFile(routes.pagesDir);
    final newPage = newA.pageFile(oldPage.parent);
    // Only the files that are there. A tab shell has a connector and no ui
    // page — `add-tabs` writes an `AutoTabsRouter` host, not a screen — and a
    // move of a file that does not exist was previewed as though it would
    // happen, then refused at the apply.
    final moves = <Move>[
      for (final (from, to) in [
        (oldPage, newPage),
        (oldConnector, newConnector),
      ])
        if (from.existsSync()) (from: from.path, to: to.path),
    ];
    final moved = {for (final m in moves) p.normalize(m.from): m.to};

    final rename = RenameEdits(
      identifiers: {
        oldA.connectorClass: newA.connectorClass,
        oldA.pageClass: newA.pageClass,
        oldA.routeType: newA.routeType,
      },
      // The files that moved: URIs naming them follow.
      relocation: Relocation(
        moveOf: (path) => moved[p.normalize(path)],
        packages: repo.packageLibs(),
      ),
      // The two strings a page rename owns: the route path auto_route derives
      // from the page name (a custom one does not match and is kept), and the
      // placeholder the page scaffold writes.
      literals: {
        oldA.defaultPath: newA.defaultPath,
        oldA.pageClass: newA.pageClass,
      },
    );

    return RenamePlan(
      what: 'page "${oldN.pascal}" → "${newN.pascal}"',
      repoRoot: repoRoot,
      // The router's package and the pages'.
      declaredIn: [routes.file.path, routes.pagesDir.path],
      moves: moves,
      rename: rename,
      // The old ui page is deleted (moved) — the same reason `frx remove`
      // cleans first.
      build: .cleanBuild(
        routes.appPackageRoot.path,
        nextHint: 'regenerate the router (rename the route class)',
      ),
    );
  }

  // --- substate --------------------------------------------------------------

  RenamePlan _renameSubstate(
    Casing oldN,
    Casing newN,
    AppStateSource appState,
    String repoRoot,
  ) {
    final oldA = SubstateArtifact(oldN);
    final newA = SubstateArtifact(newN);
    final oldDir = oldA.dir(appState.reduxDir);
    final newDir = newA.dir(appState.reduxDir).path;
    if (!oldDir.existsSync()) {
      refuse('${p.relative(oldDir.path)} does not exist.');
    }
    if (Directory(newDir).existsSync()) {
      refuse('${p.relative(newDir)} already exists.');
    }

    // Every file inside the folder whose *name* carries the old snake as a
    // whole segment moves too (models/old_state.dart,
    // actions/add_old_action.dart). Only the frx-generated basenames are
    // renamed — their classes are in the identifier sweep below, so file and
    // class stay in step. A hand-written `log_in_with_email_action.dart` keeps
    // its name (its class `LogInWithEmailAction` matches no pattern), staying
    // self-consistent.
    //
    // Generated files stay behind (deleted as stale below) — build_runner
    // regenerates them under the new name. One listing sorts the folder into
    // the two.
    final renamableBases = oldA.renamableBasenames(newA);
    // Where a path under the old folder lands: the folder renamed, and a
    // frx-generated basename with it. Asked of a file on disk (to plan its
    // move) and of a URI's target (to rewrite it) — a `part` naming
    // `old_state.freezed.dart` follows the same rule the file it belongs to
    // does, though the part itself is not moved but regenerated.
    String? moveOf(String path) {
      if (!p.isWithin(oldDir.path, path)) {
        return null;
      }
      final rel = p.relative(path, from: oldDir.path);
      final base = p.basename(rel);
      final dot = base.indexOf('.');
      final stem = dot < 0 ? base : base.substring(0, dot);
      final renamed = renamableBases['$stem.dart'];
      final newBase = renamed == null
          ? base
          : p.basenameWithoutExtension(renamed) + base.substring(stem.length);
      return p.join(newDir, p.dirname(rel), newBase);
    }

    final moves = <Move>[];
    final staleGenerated = <String>[];
    for (final f in oldDir.listSync(recursive: true).whereType<File>()) {
      if (isGenerated(f.path)) {
        staleGenerated.add(f.path);
      } else {
        moves.add((from: f.path, to: moveOf(f.path)!));
      }
    }

    final rename = RenameEdits(
      identifiers: {
        // `<Pascal>Action` covers the convention of a domain action named after
        // its substate (forgot_password_action.dart → ForgotPasswordAction);
        // Add/Retrieve are the table-kind pair.
        oldA.stateType: newA.stateType,
        oldA.selectorType: newA.selectorType,
        oldA.actionClass: newA.actionClass,
        oldA.addActionClass: newA.addActionClass,
        oldA.retrieveActionClass: newA.retrieveActionClass,
      },
      // The camel field and facade getter (`state.copyWith.old(…)`,
      // `old.query`) — a common word, so renamed only where it names the slot.
      field: oldA.slot(to: newA),
      // The folder the substate lives in, and every moved file whose *name*
      // changed — imports naming either must follow, and nothing else: the
      // service folder `redux/services/connectivity/` shares the word and does
      // not move.
      relocation: Relocation(
        moveOf: moveOf,
        packages: FrxWorkspace(Directory(repoRoot)).packageLibs(),
      ),
    );

    return RenamePlan(
      what: 'substate "${oldN.pascal}" → "${newN.pascal}"',
      repoRoot: repoRoot,
      declaredIn: [appState.file.path],
      moves: moves,
      rename: rename,
      emptiedDirs: [oldDir.path],
      build: .build(
        FrxWorkspace.packageRootOf(appState.file.path),
        nextHint: 'regenerate the freezed part for the renamed state',
      ),
      // Generated files left in the old folder (freezed parts, …) would
      // linger beside nothing — drop them; build_runner remakes the new ones.
      staleGenerated: staleGenerated,
      // The one string neither the token walk nor a path rule can reach: the
      // change log's label names the substate the line beside it tests.
      afterEdits: (path, content) => StoreSource.owns(path, root: repoRoot)
          ? StoreSource.relabel(content, was: oldA.field, field: newA.field)
          : content,
    );
  }
}
