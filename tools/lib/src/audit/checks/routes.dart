import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../../ast/positions.dart';
import '../../ast/source_index.dart';
import '../../model/page_artifact.dart';
import '../../routing/routes_source.dart';
import '../../util/refusal.dart';
import '../../util/text_search.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';

/// Every route needs its connector; every page connector should be routed.
void checkRoutesAndConnectors(FrxWorkspace repo, List<Finding> into) {
  final RoutesSource routes;
  try {
    routes = RoutesSource.of(repo);
  } on FrxRefusal {
    into.add(const Finding.warn('AppRouter not found — skipped route checks.'));
    return;
  }

  final entries = routes.readRoutes();
  final routedTypes = entries.map((r) => r.routeType).toSet();

  // route → connector file
  final reported = <String>{};
  for (final entry in entries) {
    final type = entry.routeType;
    final page = PageArtifact.fromRouteType(type);
    if (page == null || !reported.add(type)) {
      continue;
    }

    if (routes.connectorFor(page, repo) == null) {
      final connector = page.connectorFile(routes.connectorsDir);
      into.add(
        Finding.error(
          'Route $type has no ${repo.rel(connector.path)}.',
          // The connector is missing; anchor on the route registration.
          file: routes.file.path,
          at: positionIn(routes.unit, entry.offset),
        ),
      );
    }
  }

  // page connector → route (only @RoutePage() connectors are meant to be
  // routed; wrappers like TopLevelPageConnector are not).
  for (final f in sourceIndex.filesUnder(routes.connectorsDir)) {
    const suffix = '_page_connector.dart';
    final fname = p.basename(f.path);
    if (!fname.endsWith(suffix)) {
      continue;
    }
    // Off the parse tree, not out of the text — and through the one module that
    // decides, so this check and the placement rules cannot come to differ.
    final unit = sourceIndex.unitIf(
      f,
      (s) => holdsWord(s, '@${PageArtifact.routePageAnnotation}'),
    );
    if (unit == null || !PageArtifact.carriesRoutePage(unit)) {
      continue;
    }
    final base = fname.substring(0, fname.length - suffix.length);
    final type = PageArtifact.parse(base).routeType;
    if (!routedTypes.contains(type)) {
      // The annotated class, so the squiggle lands on the connector and not on
      // its imports.
      final decl = unit.declarations
          .whereType<ClassDeclaration>()
          .where(PageArtifact.isRoutePage)
          .firstOrNull;
      into.add(
        Finding.warn(
          // From the root, as every finding's path is: the sweep is
          // recursive, and a basename under `connectors/` named a file that
          // is not there for one in a subfolder.
          '${repo.rel(f.path)} — $type is not registered in AppRouter.',
          file: f.path,
          at: positionIn(unit, decl?.namePart.typeName.offset),
        ),
      );
    }
  }
}
