import 'package:path/path.dart' as p;

import '../../engine/build_step.dart';
import '../../engine/changeset.dart';
import '../../model/page_artifact.dart';
import '../../routing/routes_source.dart';
import '../../routing/tab_shell_source.dart';
import '../../util/casing.dart';
import '../../util/console.dart';
import '../../workspace/frx_workspace.dart';
import '../wiring.dart';
import '../writing_command.dart';
import 'leftovers.dart';

/// `remove --kind page`: the page, its connector, and the route that reached
/// them — the inverse of `add-page`.
///
/// A page is *wired*: it is found by what the project declares (an `AppRouter`
/// route) and removing one is mostly an unwiring job.
Removal removePage(Casing name, RoutesSource routes, FrxWorkspace repo) {
  final a = PageArtifact(name);
  // Where the router finds it, which is where doctor and the route map look:
  // a connector moved into a subfolder is the page's all the same. The flat
  // path when there is none, so the report names where it was looked for.
  final connector =
      routes.connectorFor(a, repo) ?? a.connectorFile(routes.connectorsDir);
  // The page its connector imports, likewise — moved beside it, say.
  final page = routes.pageFor(a, repo) ?? a.pageFile(routes.pagesDir);
  final files = [page, connector];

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
    for (final shell in _shellsOf(a, routes, repo))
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

  return Removal(
    WritePlan(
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
      closing: '✓ Removed page "${name.pascal}".',
      // The deleted page lives in `ui`, but build_runner runs in `app`.
      build: (_) => BuildStep.cleanBuild(
        routes.appPackageRoot.path,
        nextHint: 'regenerate the router (drop the ${a.routeType} class)',
      ),
    ),
  );
}

/// The connectors of the tab shells [page] is a tab of — one per shell its
/// route is registered under.
///
/// Every registration, not the first: a page `add-page` put at the top level
/// and `add-tabs --tab` nested under a shell is found at the top level first,
/// which has no shell, and the shell's tab then outlived the route it shows.
List<TabShellSource> _shellsOf(
  PageArtifact page,
  RoutesSource routes,
  FrxWorkspace repo,
) {
  final parents = {
    for (final r in routes.readRoutes())
      if (r.routeType == page.routeType) ?r.parent,
  };
  return [
    for (final parent in parents)
      if (PageArtifact.fromRouteType(parent) case final shell?)
        if (routes.connectorFor(shell, repo) case final file?)
          TabShellSource(file),
  ];
}
