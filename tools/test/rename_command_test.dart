import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/ast/rename_edits.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/commands/rename/rename_plan.dart';
import 'package:tools/src/commands/rename/rename_sweep.dart';
import 'package:tools/src/engine/build_step.dart';
import 'package:tools/src/engine/changeset.dart';
import 'package:tools/src/engine/dart_process.dart';
import 'package:tools/src/engine/transaction.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/shape.dart';

/// `rename` over a fixture that has what the template has around a substate: a
/// service folder sharing its name, code holding a same-named member of its
/// own, tests, and generated output. What a rename must reach is the substate;
/// what it must leave is everything that merely spells it.
void main() {
  late Fixture fx;

  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  void put(String relative, String content) => fx.file(relative)
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(content);

  test(
    'renaming a substate moves its references and nothing that shares its name',
    () async {
      // The template's own shape: `redux/services/connectivity/` holds the
      // service, and `dependencies.dart` keeps it in a field called
      // `connectivity`. The token rewrite pointed both imports at
      // `services/network/` — never created — and renamed the field.
      put(
        'business/lib/redux/services/connectivity/connectivity.dart',
        'class ConnectivityService { bool get isConnected => true; }\n',
      );
      const dependencies = '''
import 'redux/services/connectivity/connectivity.dart';

class Dependencies {
  late final connectivity = ConnectivityService();

  bool get online => connectivity.isConnected;
}
''';
      put('business/lib/dependencies.dart', dependencies);
      // Tests import the moved files and read the field as lib/ does; the sweep
      // skipped them, so `business/test` stopped compiling.
      put('business/test/state_test.dart', '''
import 'package:business/redux/app_state.dart';
import 'package:business/redux/connectivity/models/connectivity_state.dart';

void main() {
  final state = AppState.initial();
  print(state.connectivity.value);
  print(const ConnectivityState());
}
''');
      // flutter_gen output is generated, and was swept as source.
      const generated =
          '// connectivity\nclass Assets { static const connectivity = 1; }\n';
      put('ui/lib/generated/assets.gen.dart', generated);

      final res = await runInProcess(fx, [
        'rename',
        'connectivity',
        'network',
        '--apply',
        '--no-format',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);

      expect(fx.read('business/lib/dependencies.dart'), dependencies);
      expect(fx.read('ui/lib/generated/assets.gen.dart'), generated);
      expect(
        fx.read('business/lib/redux/app_state.dart'),
        allOf(
          contains("import 'network/models/network_state.dart';"),
          contains('required NetworkState network,'),
          contains('network: NetworkState(),'),
        ),
      );
      expect(
        fx.read('business/test/state_test.dart'),
        allOf(
          contains(
            "import 'package:business/redux/network/models/network_state.dart';",
          ),
          contains('state.network.value'),
          contains('const NetworkState()'),
        ),
      );
    },
  );

  test('a reference in any package that depends on it follows, not only in '
      'the three a substate is wired through', () async {
    // A `storage` that reads the state classes to write them: a rename that
    // swept business, app and ui left it importing a file that had moved.
    fx
      ..put('storage/pubspec.yaml', '''
name: storage

dependencies:
  business:
    path: ../business
''')
      ..put('storage/lib/persistor.dart', '''
import 'package:business/redux/connectivity/models/connectivity_state.dart';

const kept = ConnectivityState();
''');

    final res = await runInProcess(fx, [
      'rename',
      'connectivity',
      'network',
      '--apply',
      '--no-format',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(
      fx.read('storage/lib/persistor.dart'),
      allOf(
        contains(
          "import 'package:business/redux/network/models/network_state.dart';",
        ),
        contains('const kept = NetworkState();'),
      ),
    );
  });

  test('a package that cannot see the page is not swept', () async {
    // `http_client` depends on neither `app` nor `ui`. The route-path rule
    // rewrote its endpoints to '/dashboard…' — compiling, and calling the
    // wrong URLs — and the class rule renamed a DTO whose generated half
    // kept the old name.
    const api = '''
class HomePage {}

abstract class HomeApi {
  @GET('/home')
  Future<HomePage> home();

  @GET('/home/{id}')
  Future<HomePage> one(int id);
}
''';
    fx.put('http_client/lib/api/home_api.dart', api);

    final res = await runInProcess(fx, [
      'rename',
      'home',
      'dashboard',
      '--kind',
      'page',
      '--apply',
      '--no-format',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(fx.read('http_client/lib/api/home_api.dart'), api);
    expect(
      fx.read('app/lib/navigation/app_router.dart'),
      contains('DashboardRoute'),
      reason: 'the packages that can see it still are',
    );
  });

  test('a package that cannot see the substate is not swept', () async {
    // `models` cannot import `business`, and a read of its own `connectivity`
    // field in a file that does not declare it matched the slot rule:
    // renamed, and `dart analyze models` failed.
    fx.put('models/lib/prefs.dart', '''
class Prefs {
  const Prefs({this.connectivity});

  final String? connectivity;

  Prefs copyWith({String? connectivity}) =>
      Prefs(connectivity: connectivity ?? this.connectivity);
}
''');
    const ops = '''
import 'prefs.dart';
import 'package:tools/src/engine/transaction.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

String? offline(Prefs p) => p.copyWith(connectivity: 'off').connectivity;
''';
    fx.put('models/lib/prefs_ops.dart', ops);

    final res = await runInProcess(fx, [
      'rename',
      'connectivity',
      'network',
      '--apply',
      '--no-format',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(fx.read('models/lib/prefs_ops.dart'), ops);
  });

  test('a file whose text names nothing renamed is never parsed', () {
    // Every file of every package was parsed, uncached, on the preview and
    // again on the apply — although each rule needs a word in the text.
    final names = fx.put('business/lib/names.dart', 'class Foo {}\n');
    final other = fx.put('business/lib/other.dart', 'class Other {}\n');
    final ix = SourceIndex();
    final plan = withSourceIndex(
      ix,
      () => writePlanOf(
        RenamePlan(
          what: 'Foo → Bar',
          repo: FrxWorkspace(fx.root),
          declaredIn: [fx.path('business/lib/redux/app_state.dart')],
          moves: const [],
          rename: const RenameEdits(identifiers: {'Foo': 'Bar'}),
          build: BuildStep.build(fx.path('business'), nextHint: 'build'),
        ),
      ),
    );
    expect(ix.parsesOf(other), 0);
    expect(ix.parsesOf(names), 1);
    expect(
      plan.changes.changes.whereType<EditFile>().map((e) => e.path),
      [names.path],
    );
  });

  test('a name that is both kinds ends stderr with the reason', () async {
    // `log_in` is a substate and a page. The refusal went out as a plain
    // usage error, the usage text after it, and the editor — which shows the
    // last line of stderr — warned 'Run "frx help" to see global options.'
    final res = await runInProcess(fx, ['rename', 'log_in', 'session']);
    expect(res.exitCode, 64);
    expect(
      res.stderr.trim().split('\n').last,
      contains('Disambiguate with --kind substate|page.'),
    );
    expect(res.stderr, isNot(contains('frx help')));
  });

  test('a page renamed onto a registered route names that route', () async {
    // `HomePage` is the page `Home`, whose route is `HomeRoute`; the refusal
    // spelled the route from the typed name and named a `HomePageRoute` the
    // router has never had.
    final res = await runInProcess(fx, [
      'rename',
      'log_in',
      'HomePage',
      '--kind',
      'page',
    ]);
    expect(res.exitCode, 70);
    expect(res.stderr, contains('already registers HomeRoute.'));
  });

  test('renaming a page with no ui page moves only what is there', () async {
    // A tab shell: `add-tabs` writes a connector hosting an `AutoTabsRouter`
    // and no screen in `ui`. The plan moved the missing page anyway, previewed
    // it, and the apply's pre-flight aborted on it.
    fx.file('ui/lib/pages/home_page.dart').deleteSync();

    final res = await runInProcess(fx, [
      'rename',
      'home',
      'dashboard',
      '--apply',
      '--no-format',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, isNot(contains('home_page.dart →')));
    expect(
      fx.file('app/lib/connectors/dashboard_page_connector.dart').existsSync(),
      isTrue,
    );
    expect(fx.file('ui/lib/pages/dashboard_page.dart').existsSync(), isFalse);
  });

  test('its hidden --force applies, and lets no collision through', () async {
    // `--force` is the retired `--apply`. An unwired file already at the
    // destination was refused by rename's own pre-flight; it is the base's
    // collision guard now, and a --force read as "overwrite" would have let
    // the move replace it.
    put('ui/lib/pages/dashboard_page.dart', '// mine\n');
    final router = fx.read('app/lib/navigation/app_router.dart');

    final res = await runInProcess(fx, ['rename', 'home', 'dashboard', '-f']);

    expect(res.exitCode, 70);
    expect(res.stderr, contains('dashboard_page.dart already exists.'));
    expect(res.stderr, isNot(contains('--force')), reason: 'not the remedy');
    expect(fx.read('ui/lib/pages/dashboard_page.dart'), '// mine\n');
    expect(fx.read('app/lib/navigation/app_router.dart'), router);
  });

  test('--diff names its files from the repo root, for git apply', () async {
    // The tests run from tools/ against a fixture in the temp directory, so a
    // header taken from the working directory climbs out of it with `..`.
    final res = await runInProcess(fx, [
      'rename',
      'home',
      'dashboard',
      '--diff',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    final headers = [
      for (final line in res.stdout.split('\n'))
        if (line.startsWith('--- ') || line.startsWith('+++ ')) line,
    ];
    expect(headers, isNotEmpty);
    expect(headers, everyElement(matches(RegExp(r'^(---|\+\+\+) [ab]/\w'))));
    expect(headers, contains('--- a/app/lib/navigation/app_router.dart'));
  });

  test(
    'a preview refuses the move --apply would, and names the way past',
    () async {
      // The preview skipped the guard and showed a plain move, exit 0;
      // --apply then refused with no remedy at all.
      put('ui/lib/pages/dashboard_page.dart', '// mine\n');
      final res = await runInProcess(fx, ['rename', 'home', 'dashboard']);
      expect(res.exitCode, 70);
      expect(res.stdout, contains('✗ destination already exists'));
      expect(
        res.stderr,
        contains(
          'dashboard_page.dart already exists. Move it away or remove it '
          'first.',
        ),
      );
    },
  );

  test(
    'the machine result is one shape in both states, build included',
    () async {
      Future<Map<String, Object?>> json(List<String> args) async {
        final res = await runInProcess(fx, [
          'rename',
          'home',
          'dashboard',
          ...args,
        ]);
        expect(res.exitCode, 0, reason: res.stderr);
        return jsonDecode(res.stdout) as Map<String, Object?>;
      }

      final planned = await json(['--json']);
      expect(planned.keys, [
        'command',
        'applied',
        'changes',
        'warnings',
        'build',
      ]);
      expect(planned['command'], 'rename');
      expectSameShape(
        planned,
        await json(['--apply', '--json', '--no-format']),
      );
    },
  );

  test('inside a batch transaction it stages, and unwinds with it', () async {
    final router = fx.read('app/lib/navigation/app_router.dart');
    final transaction = BatchTransaction();

    final res = await withTransaction(
      transaction,
      () => runInProcess(fx, [
        'rename',
        'home',
        'dashboard',
        '--apply',
        '--no-format',
      ]),
    );
    expect(res.exitCode, 0, reason: res.stderr);
    expect(
      transaction.afterApply,
      hasLength(1),
      reason: 'the prune and the import sort wait for the batch to settle',
    );

    expect(transaction.rollback(), isEmpty);
    expect(fx.read('app/lib/navigation/app_router.dart'), router);
    expect(
      fx.file('app/lib/connectors/home_page_connector.dart').existsSync(),
      isTrue,
    );
  });

  test('an import sort that fails is a warning carrying its output', () async {
    // `dart fix` re-sorts the directives a rename can knock out of order. Its
    // exit code went unread, so a sort that failed left the imports unsorted
    // behind a bare "✓ Renamed".
    final bin = Directory.systemTemp.createTempSync('frx_rename_dart_');
    addTearDown(() => bin.deleteSync(recursive: true));
    final dart = File(p.join(bin.path, 'dart'))
      ..writeAsStringSync('#!/bin/sh\necho "fix went sideways" >&2\nexit 65\n');
    Process.runSync('chmod', ['+x', dart.path]);

    final res = await withDartTool(
      DartTool(dart.path),
      () => runInProcess(fx, [
        'rename',
        'home',
        'dashboard',
        '--apply',
        '--no-format',
      ]),
    );

    expect(res.exitCode, 0, reason: 'the rename itself went through');
    expect(
      res.stderr,
      allOf(contains('⚠'), contains('dart fix'), contains('fix went sideways')),
    );
  }, testOn: 'posix');
}
