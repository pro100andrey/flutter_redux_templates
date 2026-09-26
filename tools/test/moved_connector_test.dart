import 'dart:convert';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// Every command that looks for a page's connector finds one the project has
/// moved.
///
/// A connector moved into `connectors/auth/` with the router's import fixed
/// compiles, `dart analyze` is clean, and `frx doctor` accepts it — it asks
/// `RoutesSource.connectorFor`, which follows the import. A command that looked
/// only at the flat path `add-page` writes called the same page missing:
/// `remove` left the file and a dangling import, `flow` refused a page
/// `flow --routes` draws, and `list-routes` handed the editor a path to
/// nothing.
void main() {
  final fx = useFixture();

  /// Moves [page]'s connector into `connectors/auth/` and points the router's
  /// import at it — the move a developer makes by hand, which compiles.
  void moveConnector(String page) {
    final flat = fx.file('app/lib/connectors/${page}_page_connector.dart');
    fx.file('app/lib/connectors/auth/${page}_page_connector.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync(flat.readAsStringSync());
    flat.deleteSync();
    final router = fx.file('app/lib/navigation/app_router.dart');
    router.writeAsStringSync(
      router.readAsStringSync().replaceFirst(
        "'../connectors/${page}_page_connector.dart'",
        "'../connectors/auth/${page}_page_connector.dart'",
      ),
    );
  }

  const moved = 'app/lib/connectors/auth/home_page_connector.dart';

  test('remove deletes it and drops the import that named it', () async {
    moveConnector('home');
    final r = await runInProcess(fx, [
      'remove',
      'home',
      '--kind',
      'page',
      '--apply',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(r.stdout, isNot(contains('not found')));
    expect(fx.file(moved).existsSync(), isFalse);
    final router = fx.read('app/lib/navigation/app_router.dart');
    expect(router, isNot(contains('HomeRoute')));
    expect(router, isNot(contains('home_page_connector.dart')));
  });

  test('remove drops an import that names it by package', () async {
    moveConnector('home');
    final router = fx.file('app/lib/navigation/app_router.dart');
    router.writeAsStringSync(
      router.readAsStringSync().replaceFirst(
        "'../connectors/auth/home_page_connector.dart'",
        "'package:app/connectors/auth/home_page_connector.dart'",
      ),
    );
    final r = await runInProcess(fx, [
      'remove',
      'home',
      '--kind',
      'page',
      '--apply',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(fx.file(moved).existsSync(), isFalse);
    expect(router.readAsStringSync(), isNot(contains('home_page_connector')));
  });

  test('a file of that name holding another connector is not it', () async {
    // Two folders, one basename: the admin one declares
    // AdminSettingsPageConnector, and was the first the router imported —
    // so `remove settings` deleted and unimported it.
    fx
      ..put(
        'app/lib/connectors/admin/settings_page_connector.dart',
        '@RoutePage()\nclass AdminSettingsPageConnector {}\n',
      )
      ..put(
        'app/lib/connectors/user/settings_page_connector.dart',
        '@RoutePage()\nclass SettingsPageConnector {}\n',
      );
    final router = fx.file('app/lib/navigation/app_router.dart');
    router.writeAsStringSync(
      router
          .readAsStringSync()
          .replaceFirst(
            "import '../connectors/home_page_connector.dart';",
            "import '../connectors/admin/settings_page_connector.dart';\n"
                "import '../connectors/home_page_connector.dart';",
          )
          .replaceFirst(
            "import '../connectors/log_in_page_connector.dart';",
            "import '../connectors/log_in_page_connector.dart';\n"
                "import '../connectors/user/settings_page_connector.dart';",
          )
          .replaceFirst(
            "    AutoRoute(page: HomeRoute.page, path: '/home'),",
            "    AutoRoute(page: HomeRoute.page, path: '/home'),\n"
                "    AutoRoute(page: AdminSettingsRoute.page, path: '/admin'),\n"
                "    AutoRoute(page: SettingsRoute.page, path: '/settings'),",
          ),
    );

    final r = await runInProcess(fx, [
      'remove',
      'settings',
      '--kind',
      'page',
      '--apply',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(
      fx
          .file('app/lib/connectors/admin/settings_page_connector.dart')
          .existsSync(),
      isTrue,
    );
    expect(
      fx
          .file('app/lib/connectors/user/settings_page_connector.dart')
          .existsSync(),
      isFalse,
    );
    final after = router.readAsStringSync();
    expect(after, contains('admin/settings_page_connector.dart'));
    expect(after, isNot(contains('user/settings_page_connector.dart')));
  });

  test('rename moves it within the folder it was moved to', () async {
    moveConnector('home');
    final r = await runInProcess(fx, [
      'rename',
      'home',
      'dashboard',
      '--apply',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(fx.file(moved).existsSync(), isFalse);
    expect(
      fx
          .file('app/lib/connectors/auth/dashboard_page_connector.dart')
          .existsSync(),
      isTrue,
    );
    expect(
      fx.read('app/lib/navigation/app_router.dart'),
      contains("import '../connectors/auth/dashboard_page_connector.dart';"),
    );
  });

  test('list-routes --json hands the editor the file that is there', () async {
    moveConnector('home');
    final r = await runInProcess(fx, ['list-routes', '--json']);
    expect(r.exitCode, 0, reason: r.stderr);
    final rows = ((jsonDecode(r.stdout) as Map)['routes'] as List)
        .cast<Map<String, Object?>>();
    expect(
      rows.firstWhere((row) => row['route'] == 'HomeRoute')['connector'],
      fx.path(moved),
    );
  });

  test('flow reads the page, as flow --routes does', () async {
    moveConnector('home');
    final page = await runInProcess(fx, ['flow', 'home']);
    expect(page.exitCode, 0, reason: page.stderr);
    expect(page.stdout, contains('HomePageConnector'));

    final doc = await runInProcess(fx, ['flow', 'home', '--doc']);
    expect(doc.exitCode, 0, reason: doc.stderr);
    expect(doc.stdout, contains('auth/home_page_connector.dart'));
  });

  test('add-nav wires from and to moved connectors', () async {
    // Through `add-page`: a hop goes into the `_Vm`/`_Factory` pair frx
    // writes, and the fixture's stubs have neither.
    for (final page in ['account', 'profile']) {
      final r = await runInProcess(fx, ['add-page', page, '--no-format']);
      expect(r.exitCode, 0, reason: r.stderr);
      moveConnector(page);
    }

    final r = await runInProcess(fx, [
      'add-nav',
      'account',
      'profile',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    final connector = fx.read(
      'app/lib/connectors/auth/account_page_connector.dart',
    );
    expect(connector, contains('onTapProfile'));
    // One folder deeper, one `..` more: the import written for the flat path
    // names a `connectors/navigation/` that is not there.
    expect(
      connector,
      contains("import '../../navigation/app_router.dart';"),
    );
    expect(connector, isNot(contains("'../navigation/")));
  });
}
