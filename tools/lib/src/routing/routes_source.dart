import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/ast_edit.dart';
import '../ast/construction.dart';
import '../ast/declarations.dart';
import '../ast/directives.dart';
import '../ast/file_source.dart';
import '../ast/function_bodies.dart';
import '../ast/import_edits.dart';
import '../ast/source_index.dart';
import '../ast/workspace_uri.dart';
import '../model/page_artifact.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';
import '../workspace/locate_file.dart';
import '../workspace/material_library.dart';
import 'route_entry.dart';
import 'route_results.dart';
import 'router_ast.dart';

export 'route_entry.dart';
export 'route_results.dart';

/// Reads and edits `app/lib/navigation/app_router.dart` via the analyzer AST.
///
/// The auto_route analogue of `AppStateSource`: instead of hand-editing the
/// `routes` list (and the connector import, and the auth-area set) after
/// generating a page, `frx add-page` inserts them at precise AST offsets. Only
/// parses — no package config needed — and leans on `dart format` to normalize
/// whitespace afterwards.
class RoutesSource extends FileSource {
  RoutesSource(super.file);

  /// The `app_router.dart` of an already-resolved workspace.
  ///
  /// [FrxWorkspace] keys on this very file, so the two cannot disagree about
  /// where the router is — which makes re-walking the tree from a command that
  /// already holds a workspace a second answer to a question already answered.
  factory RoutesSource.of(FrxWorkspace repo) =>
      // Normalised for the reason `locateFile` gives: the constant holds `/`.
      RoutesSource(File(p.normalize(p.join(repo.root.path, _relativePath))));

  /// Finds `app_router.dart` by walking up from [startDir] (or the current
  /// directory) until `app/lib/navigation/app_router.dart` is found.
  factory RoutesSource.locate({String? startDir}) =>
      RoutesSource(locateFile(_relativePath, startDir: startDir));

  /// Path of `app_router.dart` relative to the repo root.
  static const _relativePath = 'app/lib/navigation/app_router.dart';

  /// The monorepo root — the directory that holds `app/`, `ui/`, … Derived by
  /// walking up from the located file (navigation → lib → app → root).
  Directory get repoRoot => file.parent.parent.parent.parent;

  /// The `app` package root (where build_runner regenerates the routes).
  Directory get appPackageRoot => file.parent.parent.parent;

  /// The `app/lib/connectors` directory that holds the page connectors.
  Directory get connectorsDir =>
      Directory(p.join(file.parent.parent.path, 'connectors'));

  /// The file holding [page]'s connector, or null when there is none.
  ///
  /// Where `add-page` puts it, or else the file of that name the router
  /// imports: a connector moved into `connectors/auth/` with its import fixed
  /// compiles, and a check that looked only at the flat path called it
  /// missing. One answer for doctor and for the route map, so the audit and
  /// the flow docs cannot disagree about whether a page has a connector.
  ///
  /// The imported file has to declare [PageArtifact.connectorClass], not just
  /// carry its basename: `connectors/admin/settings_page_connector.dart` can
  /// hold `AdminSettingsPageConnector`, and taken for the `settings` page's
  /// connector it was what `remove` deleted and `rename` moved.
  File? connectorFor(PageArtifact page, FrxWorkspace repo) {
    final flat = page.connectorFile(connectorsDir);
    if (sourceIndex.exists(flat.path)) {
      return flat;
    }
    return importedDeclaring(
      from: file,
      source: content,
      basename: p.basename(flat.path),
      className: page.connectorClass,
      packages: repo.packageLibs(),
    );
  }

  /// The file holding [page]'s dumb widget, or null when there is none.
  ///
  /// The page-side twin of [connectorFor]: the file the connector imports
  /// under the page's basename — `package:ui/pages/auth/log_in_page.dart` or a
  /// relative path — when it declares [PageArtifact.pageClass], and else the
  /// flat path `add-page` writes. Looked for only at the flat path, a page
  /// moved into `pages/auth/` beside its moved connector was left behind by
  /// `remove`, kept its old class under `rename`, and `add-nav` wired the
  /// connector half of a hop into a page it never edited.
  File? pageFor(PageArtifact page, FrxWorkspace repo) {
    final flat = page.pageFile(pagesDir);
    final connector = connectorFor(page, repo);
    final imported = connector == null
        ? null
        : importedDeclaring(
            from: connector,
            source: sourceIndex.sourceOf(connector),
            basename: p.basename(flat.path),
            className: page.pageClass,
            packages: repo.packageLibs(),
          );
    return imported ?? (sourceIndex.exists(flat.path) ? flat : null);
  }

  /// The file [source] — the text of [from] — imports under [basename] that
  /// declares [className], or null when none of its imports does.
  ///
  /// Read off the imports as text, because the question is asked of every
  /// route by the audit and a directive is one line of a known shape; the
  /// candidate itself is parsed, and only when its basename already matched.
  static File? importedDeclaring({
    required File from,
    required String source,
    required String basename,
    required String className,
    required Map<String, String> packages,
  }) {
    for (final (:uri, offset: _) in directivesIn(source)) {
      final target = workspaceTarget(
        uri,
        from: from.absolute.path,
        packages: packages,
      );
      if (target == null || p.basename(target) != basename) {
        continue;
      }
      final candidate = File(target);
      if (sourceIndex.exists(target) &&
          classNamed(sourceIndex.unitFor(candidate), className) != null) {
        return candidate;
      }
    }
    return null;
  }

  /// The directive among [imports] that resolves to [target], relative or
  /// `package:` alike — or null when none does.
  ImportDirective? _importOf(
    List<ImportDirective> imports,
    File target,
    FrxWorkspace repo,
  ) {
    final wanted = p.normalize(target.absolute.path);
    final packages = repo.packageLibs();
    for (final d in imports) {
      if (d.uri.stringValue case final uri?
          when workspaceTarget(
                uri,
                from: file.absolute.path,
                packages: packages,
              ) ==
              wanted) {
        return d;
      }
    }
    return null;
  }

  /// The `ui/lib/pages` directory that holds the dumb pages.
  Directory get pagesDir =>
      Directory(p.join(repoRoot.path, 'ui', 'lib', 'pages'));

  /// The routes currently registered in `AppRouter.routes`, in source order,
  /// nested `children:` included — see [routeEntriesOf].
  List<RouteEntry> readRoutes() => routeEntriesOf(_routesList(unit));

  /// The route types the guard lets through while logged out — the
  /// `<Route>.name` members of `_AuthGuard._authArea`, with the `.name`
  /// dropped. Empty when there is no guard (or its set can't be read).
  Set<String> readAuthArea() {
    final set = authAreaSetOf(unit);
    if (set == null) {
      return const {};
    }

    return {
      for (final e in set.elements)
        if (e.toSource() case final member when member.endsWith('.name'))
          member.substring(0, member.length - '.name'.length),
    };
  }

  /// Wires a page into `AppRouter`: adds the connector import (kept sorted
  /// among the relative imports), an
  /// `AutoRoute(page: <Route>.page, path: '<path>')` entry in `routes`, and —
  /// when [public] — the route name in the guard's `_authArea` set. Idempotent
  /// when the route is already registered.
  RouteWireResult wirePage({
    required String routeType,
    required String connectorImport,
    required String path,
    required bool public,
    MaterialLibrary? material,
  }) {
    final (source: content, :unit) = snapshotToEdit;
    final list = _routesList(unit);

    if (registeredRoute(list, routeType) != null) {
      return RouteWireResult.wired(content);
    }

    final edits = <Edit>[];
    final changes = <String>[];
    final warnings = <String>[];

    // 1) AutoRoute entry.
    final entry = "AutoRoute(page: $routeType.page, path: '$path')";
    edits.add(
      insertIntoList(
        elements: list.elements,
        closer: list.rightBracket,
        element: entry,
      ),
    );
    changes.add('routes: $entry');

    // 2) auth-area membership, when the page is reachable while logged out.
    if (public) {
      final authArea = authAreaSetOf(unit);
      if (authArea == null) {
        warnings.add(
          "--public: could not find the guard's _authArea set — the route was "
          'NOT added to it. Add "$routeType.name" manually if the page should '
          'be reachable while logged out.',
        );
      } else if (authAreaMember(authArea, routeType) == null) {
        edits.add(
          insertIntoList(
            elements: authArea.elements,
            closer: authArea.rightBracket,
            element: '$routeType.name',
          ),
        );
        changes.add('_authArea: $routeType.name');
      }
    }

    // 3) the connector import, sorted among the relative imports — and, for a
    // route with path params, Flutter's: its generated args class references
    // `Key`, and the generated `.gr.dart` is a `part`, so this library must
    // import it.
    final added = addImports(applyEdits(content, edits), [
      connectorImport,
      ?material?.uri,
    ]);

    return RouteWireResult(
      source: added.source,
      changes: [...added.changes, ...changes],
      alreadyWired: false,
      warnings: warnings,
    );
  }

  /// Wires a tab flow into `AppRouter`: adds the shell + every tab connector
  /// import, and a nested
  /// `AutoRoute(page: <Shell>.page, path: '<path>', children: [...])`, whose
  /// children are `AutoRoute(page: <Tab>.page, path: '<tab>')`
  /// entry. Idempotent when the shell route is already registered.
  ///
  /// The imports go in through [addImports] — one re-parse each, so several
  /// relative imports each land in their own sorted position instead of
  /// colliding — and after the entry, whose offset an import above it would
  /// move.
  RouteWireResult wireTabsRoute({
    required String shellRoute,
    required List<String> connectorImports,
    required String path,
    required List<({String route, String path})> tabs,
  }) {
    final (source: content, :unit) = snapshotToEdit;
    final list = _routesList(unit);

    if (registeredRoute(list, shellRoute) != null) {
      return RouteWireResult.wired(content);
    }

    final children = tabs
        .map((t) => "AutoRoute(page: ${t.route}.page, path: '${t.path}')")
        .join(', ');
    final entry =
        "AutoRoute(page: $shellRoute.page, path: '$path', "
        'children: [$children])';
    final routed = applyEdits(content, [
      insertIntoList(
        elements: list.elements,
        closer: list.rightBracket,
        element: entry,
      ),
    ]);
    final added = addImports(routed, connectorImports);

    return RouteWireResult(
      source: added.source,
      changes: [
        ...added.changes,
        'routes: $shellRoute with ${tabs.length} tab(s)',
      ],
      alreadyWired: false,
    );
  }

  /// Removes a page from `AppRouter`: drops every
  /// `AutoRoute(page: <routeType> .page, …)` entry — top-level and nested
  /// under a shell alike — the import that resolves to [connector], and
  /// `<routeType>.name` from the guard's `_authArea` set when present. The
  /// inverse of [wirePage]; `found: false` when no such route is registered. A
  /// removed entry carrying nested `children` (a tab shell) is flagged so the
  /// caller can note the child pages were left in place.
  RouteUnwireResult unwirePage({
    required String routeType,
    required File connector,
    required FrxWorkspace repo,
  }) {
    final (source: content, :unit) = snapshotToEdit;
    final list = _routesList(unit);

    // Nested inside another of the same route's registrations, an entry goes
    // with that one: removed twice, the two splices would overlap.
    final registered = registrationsOf(list, routeType);
    final outermost = [
      for (final route in registered)
        if (!_nestedIn(route, registered)) route,
    ];
    if (outermost.isEmpty) {
      return RouteUnwireResult.absent(content);
    }

    final edits = removeListItems(content, [
      for (final route in outermost) route.element,
    ]);
    final twice = outermost.length > 1;
    final changes = <String>[
      'route $routeType${twice ? ' (${outermost.length} registrations)' : ''}',
    ];
    final warnings = <String>[];

    if (outermost.any((r) => namedArgumentIn(r.args, 'children') != null)) {
      warnings.add(
        '$routeType has nested children (a tab shell) — its child tab pages '
        'and '
        'their connectors were left in place; remove them separately.',
      );
    }

    // The connector import, by the file it names rather than by its text: a
    // connector moved into a subfolder is not imported by the path add-page
    // writes, and matched on text its import would stay behind naming nothing.
    final imports = importsOf(unit);
    final imp = _importOf(imports, connector, repo);
    if (imp != null) {
      edits.add(removeDirective(content, imp));
      changes.add("import '${imp.uri.stringValue}'");
    }

    // Auth-area membership, if the page was reachable while logged out.
    final authArea = authAreaSetOf(unit);
    if (authArea != null) {
      final member = authAreaMember(authArea, routeType);
      if (member != null) {
        edits.add(removeListItem(content, member));
        changes.add('_authArea: $routeType.name');
      }
    }

    // Prune the Flutter import once the last param route is gone. `add-page`
    // adds it only for a route with path params, so the generated `.gr.dart`
    // args class (which references `Key`) compiles; `app_router.dart` itself
    // uses no material symbols. Left dangling it would be an unused-import
    // lint, so drop it when no route path *other than the one leaving* carries
    // a `:` segment — judged on the same tree as the edits above, with the
    // removed entry (and, for a shell, its children) left out.
    if (!anyParamPath(list, except: outermost)) {
      for (final MaterialLibrary(:uri) in MaterialLibrary.values) {
        final materialImport = importNamed(imports, uri);
        if (materialImport != null && !identical(materialImport, imp)) {
          edits.add(removeDirective(content, materialImport));
          changes.add("import '$uri'");
        }
      }
    }

    return RouteUnwireResult(
      source: applyEdits(content, edits),
      changes: changes,
      found: true,
      warnings: warnings,
    );
  }

  /// Whether [route] sits under one of [others] other than itself.
  static bool _nestedIn(PageRouteNode route, List<PageRouteNode> others) {
    for (var at = route.parent; at != null; at = at.parent) {
      if (others.any((o) => identical(o.element, at!.element))) {
        return true;
      }
    }
    return false;
  }

  /// The `[...]` literal returned by `AppRouter`'s `routes` getter.
  ListLiteral _routesList(CompilationUnit unit) {
    final getter = getterNamed(classIn(unit, 'AppRouter').body, 'routes');
    if (getter == null) {
      throw FrxRefusal('AppRouter.routes getter not found in "${file.path}".');
    }

    final expr = resultOf(getter.body);
    if (expr is! ListLiteral) {
      throw const FrxRefusal(
        'AppRouter.routes does not return a list literal — cannot wire '
        'automatically.',
      );
    }
    return expr;
  }
}
