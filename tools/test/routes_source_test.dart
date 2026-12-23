import 'package:test/test.dart';
import 'package:tools/src/model/page_artifact.dart';
import 'package:tools/src/routing/routes_source.dart';
import 'package:tools/src/workspace/frx_workspace.dart';
import 'package:tools/src/workspace/material_library.dart';

import 'support/parses.dart';
import 'support/temp_tree.dart';

const _appRouter = '''
import 'package:auto_route/auto_route.dart';
import 'package:business/redux/app_state.dart';

import '../connectors/home_page_connector.dart';
import '../connectors/log_in_page_connector.dart';

part 'app_router.gr.dart';

@AutoRouterConfig(replaceInRouteName: 'PageConnector|Page,Route')
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: LogInRoute.page, path: '/log-in'),
    AutoRoute(page: HomeRoute.page, path: '/home'),
  ];
}

class _AuthGuard extends AutoRouteGuard {
  static const _authArea = {
    LogInRoute.name,
  };
}
''';

/// Unwires [routeType] with the connector `add-page` writes for it, beside
/// [source]'s router — imported by the path the router's own imports spell.
RouteUnwireResult _unwire(RoutesSource source, String routeType) =>
    source.unwirePage(
      routeType: routeType,
      connector: PageArtifact.fromRouteType(
        routeType,
      )!.connectorFile(source.connectorsDir),
      repo: FrxWorkspace(source.file.parent),
    );

/// A router registering exactly [routes], in a tree of its own.
RoutesSource _sourceOf(String routes) => RoutesSource(
  TempTree('frx_routes_').put('app_router.dart', '''
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
$routes
  ];
}
'''),
);

void main() {
  _fullPathTests();
  _routeSubclassTests();
  late RoutesSource source;

  setUp(
    () => source = RoutesSource(
      TempTree('frx_routes_').put('app_router.dart', _appRouter),
    ),
  );

  test('readRoutes lists the registered routes with their paths', () {
    final routes = source.readRoutes();
    expect(routes.map((r) => r.routeType), ['LogInRoute', 'HomeRoute']);
    expect(routes.map((r) => r.path), ['/log-in', '/home']);
  });

  test(
    'wire adds a public route + connector import + auth-area membership',
    () {
      final r = source.wirePage(
        routeType: 'IntroRoute',
        connectorImport: '../connectors/intro_page_connector.dart',
        path: '/intro',
        public: true,
      );
      expect(r.alreadyWired, isFalse);
      expect(r.warnings, isEmpty);
      expect(
        r.source,
        contains("import '../connectors/intro_page_connector.dart';"),
      );
      expect(
        r.source,
        contains("AutoRoute(page: IntroRoute.page, path: '/intro')"),
      );
      expect(r.source, contains('IntroRoute.name'));
      expectParses(r.source);

      source.file.writeAsStringSync(r.source);
      expect(
        source.readRoutes().map((e) => e.routeType),
        contains('IntroRoute'),
      );
    },
  );

  test('wire is idempotent and exact-matches the page argument', () {
    final r = source.wirePage(
      routeType: 'HomeRoute',
      connectorImport: '../connectors/home_page_connector.dart',
      path: '/home',
      public: false,
    );
    expect(r.alreadyWired, isTrue);
    expect(r.source, _appRouter);
  });

  test('two imports added at once each land in their own section', () {
    // A router importing no connector yet: the connector import opens the
    // relative block after the last import, and Flutter's sorts after that
    // same import in the package block — one offset, computed against one
    // parse, so the package import could land below the relative one.
    source.file.writeAsStringSync('''
import 'package:auto_route/auto_route.dart';

part 'app_router.gr.dart';

class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [];
}
''');
    final r = source.wirePage(
      routeType: 'ItemRoute',
      connectorImport: '../connectors/item_page_connector.dart',
      path: '/item/:id',
      public: false,
      material: MaterialLibrary.flutter,
    );
    final material = r.source.indexOf(
      "import 'package:flutter/material.dart';",
    );
    final connector = r.source.indexOf(
      "import '../connectors/item_page_connector.dart';",
    );
    expect(material, greaterThan(0));
    expect(connector, greaterThan(material), reason: r.source);
    expect(r.changes.take(2), [
      "import '../connectors/item_page_connector.dart';",
      "import 'package:flutter/material.dart';",
    ]);
    expectParses(r.source);
  });

  test('unwire is the inverse of wire (route set returns to the original)', () {
    final wired = source.wirePage(
      routeType: 'IntroRoute',
      connectorImport: '../connectors/intro_page_connector.dart',
      path: '/intro',
      public: true,
    );
    source.file.writeAsStringSync(wired.source);

    final unwired = _unwire(source, 'IntroRoute');
    expect(unwired.found, isTrue);
    source.file.writeAsStringSync(unwired.source);

    expect(source.readRoutes().map((r) => r.routeType), [
      'LogInRoute',
      'HomeRoute',
    ]);
    expect(unwired.source, isNot(contains('IntroRoute')));
    expect(unwired.source, isNot(contains('intro_page_connector')));
    expectParses(unwired.source);
  });
}

void _fullPathTests() {
  group('fullPath', () {
    test('a tab child hangs off its shell', () {
      final routes = _sourceOf('''
    AutoRoute(page: AccountRoute.page, path: '/account', children: [
      AutoRoute(page: ProfileRoute.page, path: 'profile'),
    ]),
''').readRoutes();
      final profile = routes.firstWhere((r) => r.routeType == 'ProfileRoute');
      // `path` stays the source fact; `fullPath` is the address that exists.
      expect(profile.path, 'profile');
      expect(profile.fullPath, '/account/profile');
    });

    test('a child path starting with / ignores its shell', () {
      final routes = _sourceOf('''
    AutoRoute(page: AccountRoute.page, path: '/account', children: [
      AutoRoute(page: RootRoute.page, path: '/root'),
    ]),
''').readRoutes();
      // auto_route treats a leading slash as absolute — joining it would state
      // an address the router never serves.
      expect(
        routes.firstWhere((r) => r.routeType == 'RootRoute').fullPath,
        '/root',
      );
    });

    test('an empty child path is the shell itself', () {
      final routes = _sourceOf('''
    AutoRoute(page: AccountRoute.page, path: '/account', children: [
      AutoRoute(page: ProfileRoute.page, path: ''),
    ]),
''').readRoutes();
      // The tab you land on when you open the shell — not `/account/`.
      expect(
        routes.firstWhere((r) => r.routeType == 'ProfileRoute').fullPath,
        '/account',
      );
    });

    test('a child of a pathless shell says so instead of guessing', () {
      final routes = _sourceOf('''
    AutoRoute(page: ShellRoute.page, children: [
      AutoRoute(page: TabRoute.page, path: 'tab'),
    ]),
''').readRoutes();
      // auto_route derives the shell's path from its page name, which frx
      // cannot know. Reporting `tab` would be the address-that-does-not-exist
      // this composition was added to stop printing.
      expect(
        routes.firstWhere((r) => r.routeType == 'TabRoute').fullPath,
        '…/tab',
      );
    });

    test('a relative path at top level is not treated as nested', () {
      final routes = _sourceOf(
        "    AutoRoute(page: HomeRoute.page, path: 'home'),\n",
      ).readRoutes();
      // No shell above it, so nothing is missing — it is the path as written.
      expect(routes.single.fullPath, 'home');
    });

    test('a top-level route is its own full path', () {
      final routes = _sourceOf(
        "    AutoRoute(page: HomeRoute.page, path: '/home'),\n",
      ).readRoutes();
      expect(routes.single.fullPath, '/home');
    });

    test('two levels of nesting compose all the way down', () {
      final routes = _sourceOf('''
    AutoRoute(page: ShopRoute.page, path: '/shop', children: [
      AutoRoute(page: AccountRoute.page, path: 'account', children: [
        AutoRoute(page: ProfileRoute.page, path: 'profile'),
      ]),
    ]),
''').readRoutes();
      expect(
        routes.firstWhere((r) => r.routeType == 'ProfileRoute').fullPath,
        '/shop/account/profile',
      );
    });
  });
}

void _routeSubclassTests() {
  group('route subclasses', () {
    test('every page-carrying subclass registers a route', () {
      final routes = _sourceOf('''
    AutoRoute(page: HomeRoute.page, path: '/home'),
    CustomRoute<void>(
      page: SettingsRoute.page,
      path: '/settings',
      opaque: false,
      transitionsBuilder: TransitionsBuilders.fadeIn,
    ),
    MaterialRoute(page: AboutRoute.page, path: '/about'),
    CupertinoRoute<bool>(page: PickerRoute.page, path: '/picker'),
    AdaptiveRoute<void>(page: ShareRoute.page, path: '/share'),
''').readRoutes();
      // auto_route spells a transition as a subclass, not as an argument: a
      // sheet over the screen behind it is a `CustomRoute(opaque: false)`.
      // Matching the base class by name hid such a screen from every reader at
      // once — the route list omitted it, doctor called its connector
      // unregistered, and `flow` deleted its document as a page that had gone.
      expect(routes.map((r) => r.routeType), [
        'HomeRoute',
        'SettingsRoute',
        'AboutRoute',
        'PickerRoute',
        'ShareRoute',
      ]);
      // The type argument is off the name by the time it is matched, and the
      // rest of the entry is read exactly as an `AutoRoute`'s would be.
      expect(
        routes.firstWhere((r) => r.routeType == 'SettingsRoute').path,
        '/settings',
      );
    });

    test('a RedirectRoute registers no page', () {
      final routes = _sourceOf('''
    AutoRoute(page: HomeRoute.page, path: '/home'),
    RedirectRoute(path: '/old-home', redirectTo: '/home'),
''').readRoutes();
      // It carries no `page:` at all — auto_route supplies `PageInfo.redirect`
      // itself. Admitting it would enter a route typed `<unknown>` and let
      // `remove` treat a redirect as a screen.
      expect(routes.map((r) => r.routeType), ['HomeRoute']);
    });

    test('a CustomRoute unwires like any other route', () {
      final source = _sourceOf('''
    AutoRoute(page: HomeRoute.page, path: '/home'),
    CustomRoute<void>(page: SettingsRoute.page, path: '/settings', opaque: false),
''');
      final unwired = _unwire(source, 'SettingsRoute');
      // `remove` reads through the same predicate, so a screen frx could not
      // see was also one it could not delete.
      expect(unwired.found, isTrue);
      expect(unwired.source, isNot(contains('SettingsRoute')));
      expectParses(unwired.source);
    });

    test('a tab nested in a shell unwires, and a nested one is registered', () {
      // `readRoutes` saw the tab and the unwiring did not: `remove feed` said
      // "route FeedRoute not registered — nothing to unwire", deleted the
      // connector and left the route naming it.
      final source = _sourceOf('''
    AutoRoute(page: MainRoute.page, path: '/main', children: [
      AutoRoute(page: FeedRoute.page, path: 'feed'),
      AutoRoute(page: ProfileRoute.page, path: 'profile'),
    ]),
''');
      final wired = source.wirePage(
        routeType: 'FeedRoute',
        connectorImport: '../connectors/feed_page_connector.dart',
        path: '/feed',
        public: false,
      );
      expect(wired.alreadyWired, isTrue);

      final unwired = _unwire(source, 'FeedRoute');
      expect(unwired.found, isTrue);
      expect(unwired.source, isNot(contains('FeedRoute')));
      expect(unwired.source, contains('ProfileRoute.page'));
      expectParses(unwired.source);
    });

    test('a page registered twice loses both registrations', () {
      // `add-page details` then `add-tabs shell --tab details …`: the first
      // registration went and the nested one stayed, naming a connector the
      // removal had deleted.
      final source = _sourceOf('''
    AutoRoute(page: DetailsRoute.page, path: '/details'),
    AutoRoute(page: ShellRoute.page, path: '/shell', children: [
      AutoRoute(page: DetailsRoute.page, path: 'details'),
      AutoRoute(page: FeedRoute.page, path: 'feed'),
    ]),
''');
      final unwired = _unwire(source, 'DetailsRoute');
      expect(unwired.found, isTrue);
      expect(unwired.source, isNot(contains('DetailsRoute')));
      expect(unwired.source, contains('FeedRoute.page'));
      expectParses(unwired.source);
    });
  });
}
