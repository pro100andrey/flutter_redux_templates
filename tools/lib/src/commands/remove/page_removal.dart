import 'package:path/path.dart' as p;

import '../../engine/build_step.dart';
import '../../engine/changeset.dart';
import '../../engine/write_path.dart';
import '../../model/page_artifact.dart';
import '../../routing/routes_source.dart';
import '../../routing/tab_shell_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../wiring.dart';
import '../writing_command.dart';

/// `remove --kind page`: the page, its connector, and the route that reached
/// them — the inverse of `add-page`.
///
/// A page is *wired*: it is found by what the project declares (an `AppRouter`
/// route) and removing one is mostly an unwiring job.
mixin PageRemoval on WritingCommand {
  WritePlan removePage(
    Casing name,
    RoutesSource routes,
    FrxWorkspace repo, {
    required bool apply,
  }) {
    final a = PageArtifact(name);
    // Where the router finds it, which is where doctor and the route map look:
    // a connector moved into a subfolder is the page's all the same. The flat
    // path when there is none, so the report names where it was looked for.
    final connector =
        routes.connectorFor(a, repo) ?? a.connectorFile(routes.connectorsDir);
    final files = [a.pageFile(routes.pagesDir), connector];

    final unwire = routes.unwirePage(
      routeType: a.routeType,
      connector: connector,
      repo: repo,
    );
    final wiring = [
      Wiring.of(
        'Router',
        routes.file,
        unwire,
        skipped: 'route ${a.routeType} not registered — nothing to unwire.',
        way: WiringWay.unwired,
      ),
      if (_shellOf(a, routes, repo) case final shell?)
        Wiring.of(
          'Tab shell',
          shell.file,
          shell.withoutTab(a.routeType),
          skipped:
              '${a.routeType} is not a tab it can drop — left in place, '
              'with its bar item.',
          way: WiringWay.unwired,
        ),
    ];

    return WritePlan(
      changes: Changeset([
        for (final f in files)
          if (f.existsSync()) DeleteFile(f.path),
        ...wiring.edits,
      ]),
      header: 'Remove page "${name.pascal}"  (route: ${a.routeType})',
      narrate: () {
        for (final f in files) {
          if (!f.existsSync()) {
            console.out.writeln('  • ${p.relative(f.path)} — not found');
          }
        }
        console.out.writeln();
        wiring.narrate();
        for (final w in unwire.warnings) {
          console.err.writeln('⚠ $w');
        }
      },
      previewOnly: !apply,
      previewNotice: kPreviewNotice,
      closing: '✓ Removed page "${name.pascal}".',
      // The deleted page lives in `ui`, but build_runner runs in `app`.
      build: (_) => BuildStep.cleanBuild(
        routes.appPackageRoot.path,
        nextHint: 'regenerate the router (drop the ${a.routeType} class)',
      ),
    );
  }

  /// The connector of the tab shell [page] is a tab of, when it is one.
  TabShellSource? _shellOf(
    PageArtifact page,
    RoutesSource routes,
    FrxWorkspace repo,
  ) {
    final parent = routes
        .readRoutes()
        .where((r) => r.routeType == page.routeType)
        .firstOrNull
        ?.parent;
    final shell = parent == null ? null : PageArtifact.fromRouteType(parent);
    final file = shell == null ? null : routes.connectorFor(shell, repo);
    return file == null ? null : TabShellSource(file);
  }
}
