import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// The commands that had no test.
///
/// Fifteen of twenty-seven were never executed by the suite — `add-nav`,
/// `add-tabs`, `graph`, every `list-*`, and the whole simple-scaffolder family
/// — because covering one meant a subprocess against a snapshot. With the
/// console behind a sink they are function calls, so this file exists at all.
///
/// The `--json` producers get the most attention: they are the CLI's wire
/// format for the VS Code extension, and both sides used to assert the shape
/// independently from the same mental model.
void main() {
  final fx = useFixture();

  Future<Map<String, Object?>> json(List<String> args) async {
    final r = await runInProcess(fx, args);
    expect(r.exitCode, 0, reason: '${args.join(' ')}\n${r.stderr}');
    return jsonDecode(r.stdout) as Map<String, Object?>;
  }

  group('list-substates', () {
    test('--json names every wired substate with its file', () async {
      final out = await json(['list-substates', '--json']);
      final rows = (out['substates']! as List).cast<Map<String, Object?>>();
      expect(
        rows.map((r) => r['field']),
        containsAll(['connectivity', 'logIn']),
      );
      for (final r in rows.where((r) => r['file'] != null)) {
        expect(
          File(r['file']! as String).existsSync(),
          isTrue,
          reason: '${r['field']} points at a file that is not there',
        );
      }
    });

    test('the table names the same substates as the JSON', () async {
      // The two renderings drifting apart is the failure worth pinning: the
      // table is what a human reads and the JSON is what the editor reads.
      final rows =
          ((await json(['list-substates', '--json']))['substates']! as List)
              .cast<Map<String, Object?>>();
      final table = await runInProcess(fx, ['list-substates']);
      for (final r in rows) {
        expect(table.stdout, contains(r['field']! as String));
      }
    });
  });

  group('list-routes', () {
    test('--json names every registered route and its path', () async {
      final out = await json(['list-routes', '--json']);
      final rows = (out['routes']! as List).cast<Map<String, Object?>>();
      expect(rows.map((r) => r['route']), contains('LogInRoute'));
      expect(
        rows.firstWhere((r) => r['route'] == 'LogInRoute')['path'],
        '/log-in',
      );
    });
  });

  group('list-widget-dirs', () {
    // The fixture has `ui/lib/widgets/.keep` and no .dart anywhere, which is
    // deliberately the empty case: a folder with no widget in it is not an
    // established home.
    test(
      '--json reports an empty repo as no folders, not as a failure',
      () => expectLater(
        json(['list-widget-dirs', '--json']).then((o) => o['dirs']),
        completion(isEmpty),
      ),
    );
  });

  group('list-mixins', () {
    test('--json carries the catalogue the editor filters on', () async {
      final out = await json(['list-mixins', '--json']);
      final rows = (out['mixins']! as List).cast<Map<String, Object?>>();
      expect(rows, hasLength(greaterThan(5)));
      final retry = rows.firstWhere((m) => m['name'] == 'retry');
      expect(retry['clause'], 'Retry');
      expect(retry['summary'], isNotEmpty);
      // `conflictsWith` arrives with implications folded in — that is what lets
      // the picker filter by set membership instead of re-deriving the rule.
      expect(retry['conflictsWith'], contains('debounce'));
    });

    test(
      '--json also carries the mixins the project itself declares',
      () async {
        // The catalogue is async_redux's, so the one mixin in this architecture
        // that *must* go last — the app's own `WaitingAction` — was absent from
        // the command whose job is to say what combines with what. It reads the
        // repo now, which is what `--root` had been accepted and ignored for.
        fx.put('business/lib/redux/common/action.dart', '''
mixin WaitingAction on ReduxAction<AppState> {
  @override
  Future<void> before() async {
    dispatchSync(WaitAction.add(this));
    await super.before();
  }

  @override
  void after() {
    super.after();
    dispatchSync(WaitAction.remove(this));
  }
}

mixin MarksRowBusy on Action {
  @override
  void after() => dispatchSync(ClearBusyAction());
}
''');

        final out = await json(['list-mixins', '--json']);
        final rows = (out['projectMixins']! as List)
            .cast<Map<String, Object?>>();
        final byName = {for (final m in rows) m['name']: m};

        expect(byName.keys, containsAll(['WaitingAction', 'MarksRowBusy']));
        expect(byName['WaitingAction']!['on'], 'ReduxAction<AppState>');
        expect(byName['WaitingAction']!['swallowsAfter'], isFalse);
        // The shape the whole mixin-order defect was: an `after()` that cleans
        // up and returns, so anything mixed in before it never runs.
        expect(byName['MarksRowBusy']!['swallowsAfter'], isTrue);
      },
    );

    test('a root with no project still answers about async_redux', () async {
      // It reads the repo now, so "reads nothing from disk" is no longer the
      // property. This one is: the catalogue is compiled in, and a `--root`
      // with nothing to read costs the caller nothing.
      final r = await runInProcess(fx, [
        'list-mixins',
        '--json',
        '--root',
        Directory.systemTemp.path,
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
    });
  });

  group('graph', () {
    test('--json joins substates, actions and pages into one graph', () async {
      final out = await json(['graph', '--json']);
      final nodes = (out['nodes']! as List).cast<Map<String, Object?>>();
      final kinds = nodes.map((n) => n['kind']).toSet();
      expect(kinds, contains('substate'));
      expect(kinds, contains('page'));
      expect(out['edges'], isA<List<Object?>>());
      // Every edge points at a node that exists — the property a consumer
      // relies on and nothing checked.
      final ids = nodes.map((n) => n['id']).toSet();
      for (final e in (out['edges']! as List).cast<Map<String, Object?>>()) {
        expect(ids, contains(e['from']), reason: 'dangling from: $e');
        expect(ids, contains(e['to']), reason: 'dangling to: $e');
      }
    });

    test(
      '--focus on an unknown id is a usage error, not an empty graph',
      () async {
        final r = await runInProcess(fx, [
          'graph',
          '--json',
          '--focus',
          'nope',
        ]);
        expect(r.exitCode, isNot(0));
      },
    );

    test('--focus takes a symbol, not only a node id', () async {
      // Through the same resolver `frx which` and the editor's F2 use — a
      // second implementation of "what does LogInRoute mean" is how conventions
      // fork.
      for (final token in ['page:logIn', 'LogInRoute', 'LogInPageConnector']) {
        final out = await json(['graph', '--json', '--focus', token]);
        expect(
          (out['focus']! as Map<String, Object?>)['node'],
          'page:logIn',
          reason: token,
        );
      }
    });

    test('--focus takes a bare artifact name', () async {
      final out = await json(['graph', '--json', '--focus', 'log_in']);
      final focus = out['focus']! as Map<String, Object?>;
      expect(focus['node'], anyOf('page:logIn', 'substate:logIn'));
    });

    test(
      '--focus takes one field of a substate, however it is spelled',
      () async {
        // The last is how the orphan list names one.
        for (final token in [
          'logIn.value',
          'log_in.value',
          'field:logIn.value',
        ]) {
          final out = await json(['graph', '--json', '--focus', token]);
          final focus = out['focus']! as Map<String, Object?>;
          expect(focus['node'], 'substate:logIn', reason: token);
          expect(focus['field'], 'value', reason: token);
        }
        final text = await runInProcess(fx, [
          'graph',
          '--focus',
          'logIn.value',
        ]);
        expect(text.stdout, contains('substate:logIn .value'));
      },
    );

    test(
      '--focus on a field the slice does not have names the ones it has',
      () async {
        // Answered with whatever touches the whole slice, a typo reads as
        // "only the persistor".
        final r = await runInProcess(fx, ['graph', '--focus', 'logIn.valeu']);
        expect(r.exitCode, isNot(0));
        expect(r.stderr, contains('no field `valeu`'));
        expect(r.stderr, contains('value'));
      },
    );

    test('the applied bound is stated in both modes', () async {
      final out = await json([
        'graph',
        '--json',
        '--focus',
        'page:logIn',
        '--depth',
        '1',
      ]);
      final focus = out['focus']! as Map<String, Object?>;
      expect(focus['depth'], 1);
      expect(focus['truncated'], isA<bool>());

      final text = await runInProcess(fx, [
        'graph',
        '--focus',
        'page:logIn',
        '--depth',
        '1',
      ]);
      expect(text.stdout, contains('depth 1'));
    });

    test('an inbound walk is unbounded unless a depth is given', () async {
      final out = await json([
        'graph',
        '--json',
        '--focus',
        'page:logIn',
        '--direction',
        'inbound',
      ]);
      expect((out['focus']! as Map<String, Object?>)['depth'], isNull);
      expect((out['focus']! as Map<String, Object?>)['truncated'], isFalse);
    });

    test('--depth all is the unbounded spelling for any direction', () async {
      final out = await json([
        'graph',
        '--json',
        '--focus',
        'page:logIn',
        '--depth',
        'all',
      ]);
      expect((out['focus']! as Map<String, Object?>)['depth'], isNull);
    });

    test('the text mode names what it found rather than counting it', () async {
      // "3 substates, 7 reads" answers no question a reader of this command has
      // — least of all "what breaks if I touch this".
      final r = await runInProcess(fx, ['graph']);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('logIn'));
      expect(r.stdout, contains('→'), reason: 'edges are named from → to');
    });

    test('--direction and --depth need a --focus to apply to', () async {
      for (final flag in [
        ['--direction', 'inbound'],
        ['--depth', '2'],
      ]) {
        final r = await runInProcess(fx, ['graph', ...flag]);
        expect(r.exitCode, 64, reason: flag.join(' '));
      }
    });
  });

  group('which', () {
    test('--json resolves a generated name back to its artifact', () async {
      final out = await json(['which', 'LogInPageConnector', '--json']);
      expect(out['kind'], 'page');
      expect(out['name'], 'log_in');
      expect(out['suffix'], 'PageConnector');
    });

    test(
      'a name nothing wires is kind:null and exit 1 — a no, not a failure',
      () async {
        // `grep`'s convention: 1 is "looked, and no", 70 stays "could not
        // look" (no project under --root). It exited 0 with the same JSON,
        // which read as success to a shell's `&&` and to an agent gating a
        // rename on it. The editor is unaffected: `queries.which` passes
        // `ignoreCode` to its `_json` helper and reads the JSON, and it
        // returned null for `kind: null` before as well — so "not an
        // artifact" and "frx broke" both already fell back to Dart-Code's F2;
        // the exit code now tells the two apart for everyone else.
        final r = await runInProcess(fx, ['which', 'NoSuchThing', '--json']);
        expect(r.exitCode, 1);
        expect(jsonDecode(r.stdout), {'kind': null});
      },
    );
  });

  group('add-tabs', () {
    test(
      'scaffolds the shell and every tab, and wires the nested route',
      () async {
        final r = await runInProcess(fx, [
          'add-tabs',
          'account',
          '-t',
          'profile',
          '-t',
          'settings',
          '--no-format',
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        for (final rel in [
          'ui/lib/pages/profile_page.dart',
          'ui/lib/pages/settings_page.dart',
          'app/lib/connectors/profile_page_connector.dart',
          'app/lib/connectors/account_page_connector.dart',
        ]) {
          expect(File(fx.path(rel)).existsSync(), isTrue, reason: rel);
        }
        final router = fx.read('app/lib/navigation/app_router.dart');
        expect(router, contains('AccountRoute.page'));
        expect(router, contains('ProfileRoute.page'));
      },
    );

    test('fewer than two tabs is a usage error', () async {
      final r = await runInProcess(fx, ['add-tabs', 'account', '-t', 'only']);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('at least two'));
    });

    test('a dry run writes nothing', () async {
      final r = await runInProcess(fx, [
        'add-tabs',
        'account',
        '-t',
        'a',
        '-t',
        'b',
        '--dry-run',
      ]);
      expect(r.exitCode, 0);
      expect(r.stdout, contains('Dry run'));
      expect(File(fx.path('ui/lib/pages/a_page.dart')).existsSync(), isFalse);
      expect(
        fx.read('app/lib/navigation/app_router.dart'),
        isNot(contains('AccountRoute')),
      );
    });
  });

  group('add-nav', () {
    test('refuses a destination with no connector', () async {
      final r = await runInProcess(fx, ['add-nav', 'log_in', 'nowhere']);
      expect(r.exitCode, 70);
      expect(r.stderr, contains('NowherePageConnector'));
    });

    test(
      'refuses a destination whose connector exists but is unrouted',
      () async {
        // The check that makes the scaffold compile: auto_route generates no
        // route class for an unregistered page, so there is nothing to push.
        // Ordered after the connector check, which is why this needs a
        // connector on disk to reach it at all.
        fx.put(
          'app/lib/connectors/stray_page_connector.dart',
          '@RoutePage()\nclass StrayPageConnector {}\n',
        );
        final r = await runInProcess(fx, ['add-nav', 'log_in', 'stray']);
        expect(r.exitCode, 70);
        expect(r.stderr, contains('not registered'));
      },
    );

    test('refuses a page navigating to itself', () async {
      final r = await runInProcess(fx, ['add-nav', 'log_in', 'log_in']);
      expect(r.exitCode, 64);
    });

    test('refuses it under the page-suffixed spelling too', () async {
      // `HomePage` is the `home` page; compared unstemmed, the hop was wired
      // from the page to itself.
      final r = await runInProcess(fx, ['add-nav', 'home', 'HomePage']);
      expect(r.exitCode, 64, reason: r.stdout);
    });

    test('names the callback after the page, however it is spelled', () async {
      // `profile` and `ProfilePage` are one destination: the second run is
      // the same hop, not a second callback `onTapProfilePage`.
      for (final page in ['account', 'profile']) {
        expect(
          (await runInProcess(fx, ['add-page', page, '--no-format'])).exitCode,
          0,
        );
      }
      await runInProcess(fx, ['add-nav', 'account', 'profile', '--no-format']);
      final again = await runInProcess(fx, [
        'add-nav',
        'account',
        'ProfilePage',
        '--no-format',
      ]);
      expect(again.exitCode, 0, reason: again.stderr);
      expect(again.stdout, contains('already has `onTapProfile`'));
      expect(
        fx.read('app/lib/connectors/account_page_connector.dart'),
        isNot(contains('onTapProfilePage')),
      );
    });

    test('a route parameter named like dispatch does not shadow it', () async {
      // `(dispatch) => dispatch(GoAction.push(…))` calls the int.
      for (final args in [
        ['add-page', 'account', '--no-format'],
        ['add-page', 'dest', '-p', 'dispatch:int', '--no-format'],
      ]) {
        final r = await runInProcess(fx, args);
        expect(r.exitCode, 0, reason: r.stderr);
      }
      final r = await runInProcess(fx, [
        'add-nav',
        'account',
        'dest',
        '--no-format',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      final connector = fx.read(
        'app/lib/connectors/account_page_connector.dart',
      );
      expect(connector, isNot(contains('(dispatch) =>')));
      expect(connector, contains('DestRoute(dispatch: '));
    });

    test('wires the hop, and re-running it is a no-op that says so', () async {
      // The suite reached `add-nav` only through its three refusals, so the
      // one thing it is for — five edits across two packages, and the skip
      // that keeps a second run from registering a second hop — was covered by
      // nobody.
      // Through `add-page`, because a hop is only wirable into a connector frx
      // wrote: the `_Vm`/`_Factory` pair is where the callback goes, and the
      // fixture's hand-written stubs have neither.
      for (final page in ['account', 'profile']) {
        expect(
          (await runInProcess(fx, ['add-page', page, '--no-format'])).exitCode,
          0,
        );
      }
      final connector = fx.file(
        'app/lib/connectors/account_page_connector.dart',
      );
      final first = await runInProcess(fx, [
        'add-nav',
        'account',
        'profile',
        '--no-format',
      ]);
      expect(first.exitCode, 0, reason: first.stderr);
      expect(first.stdout, contains('ProfileRoute'));
      // Five edits across two packages: the view-model field, the dispatch that
      // fills it, the argument handed to the page, and the page's own parameter
      // and field.
      expect(connector.readAsStringSync(), contains('onTapProfile'));
      expect(connector.readAsStringSync(), contains('GoAction.push'));
      expect(
        fx.read('ui/lib/pages/account_page.dart'),
        contains('onTapProfile'),
      );

      final wired = connector.readAsStringSync();
      final again = await runInProcess(fx, [
        'add-nav',
        'account',
        'profile',
        '--no-format',
      ]);
      expect(again.exitCode, 0, reason: again.stderr);
      expect(again.stdout, contains('already has `onTapProfile`'));
      expect(
        connector.readAsStringSync(),
        wired,
        reason: 'the second run registered the hop again',
      );
    });

    test('refuses a --via that is not a Dart identifier', () async {
      // It becomes a field on the view-model and a parameter on the page.
      final r = await runInProcess(fx, [
        'add-nav',
        'log_in',
        'home',
        '--via',
        'on tap!',
      ]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('identifier'));
    });

    test('refuses a --via Dart or the page widget already owns', () async {
      // Each is a legal identifier and none compiles as the page's field: a
      // reserved word, a built-in one, and the `key` every widget has.
      for (final (via, why) in [
        ('class', 'reserved'),
        ('required', 'built-in'),
        ('key', 'Widget.key'),
      ]) {
        final r = await runInProcess(fx, [
          'add-nav',
          'log_in',
          'home',
          '--via',
          via,
        ]);
        expect(r.exitCode, 64, reason: via);
        expect(r.stderr, contains(why), reason: via);
      }
    });
  });

  group('the simple scaffolders', () {
    // The commands whose whole output is new files. `add-retrofit` and
    // `add-theme-extension` were the two no test had ever run: they write into
    // `http_client/lib/api` and `ui/lib/theme/extensions`, neither of which the
    // fixture lays down, so they also pin that a scaffolder creates the
    // directory it targets.
    const cases = <(String, List<String>, String)>[
      (
        'add-service',
        ['add-service', 'clock'],
        'business/lib/redux/services/clock/clock.dart',
      ),
      ('add-model', ['add-model', 'user'], 'models/lib/user.dart'),
      (
        'add-enum',
        ['add-enum', 'status', '--value', 'idle', '--value', 'busy'],
        'models/lib/status.dart',
      ),
      (
        'add-connector',
        ['add-connector', 'avatar'],
        'app/lib/connectors/avatar_connector.dart',
      ),
      (
        'add-retrofit',
        ['add-retrofit', 'catalog'],
        'http_client/lib/api/catalog.dart',
      ),
      (
        'add-theme-extension',
        ['add-theme-extension', 'spacing'],
        'ui/lib/theme/extensions/spacing.dart',
      ),
    ];

    // What a scaffolder builds on, laid down first: a connector constructs a
    // widget, and refuses to import one that is not there.
    const given = <String, List<String>>{
      'add-connector': ['add-widget', 'avatar', '--dir', 'avatars'],
    };

    // A group per case, so a case's setUp runs before its own tests only: one
    // registered in the loop itself belongs to the enclosing group, and runs
    // before every test of every case.
    for (final (name, args, expected) in cases) {
      group(name, () {
        if (given[name] case final setup?) {
          setUp(() async {
            final r = await runInProcess(fx, [...setup, '--no-format']);
            expect(r.exitCode, 0, reason: r.stderr);
          });
        }

        test('writes what it says it wrote', () async {
          final r = await runInProcess(fx, [...args, '--no-format']);
          expect(r.exitCode, 0, reason: r.stderr);
          // The plan and the disk have to agree — the plan is what the editor
          // parses to decide which file to open.
          expect(r.stdout, contains('create'));
          expect(
            File(fx.path(expected)).existsSync(),
            isTrue,
            reason:
                '$name said it created files; $expected is not there.\n'
                '${r.stdout}',
          );
        });

        test('refuses to clobber without --force', () async {
          expect(
            (await runInProcess(fx, [...args, '--no-format'])).exitCode,
            0,
          );
          final again = await runInProcess(fx, [...args, '--no-format']);
          expect(again.exitCode, 70);
          expect(again.stderr, contains('already exists'));

          final forced = await runInProcess(fx, [
            ...args,
            '--no-format',
            '--force',
          ]);
          expect(forced.exitCode, 0, reason: forced.stderr);
        });
      });
    }
  });

  group('add-connector builds the widget add-widget wrote', () {
    // The pairing the README recommends, and one that never compiled: the
    // connector imported `package:ui/widgets/<name>.dart` — a folder
    // `add-widget` does not write into — and built `const <Name>()`, while
    // every kind `add-widget` writes takes a required argument.
    Future<String> connect(List<String> widget, String connector) async {
      final w = await runInProcess(fx, [...widget, '--no-format']);
      expect(w.exitCode, 0, reason: w.stderr);
      final c = await runInProcess(fx, [
        'add-connector',
        connector,
        '--no-format',
      ]);
      expect(c.exitCode, 0, reason: c.stderr);
      return fx.read('app/lib/connectors/${connector}_connector.dart');
    }

    test('it imports the file the widget is in', () async {
      final source = await connect([
        'add-widget',
        'pin',
        '--dir',
        'inputs',
        '--kind',
        'field',
      ], 'pin');
      expect(
        source,
        contains("import 'package:ui/inputs/pin_form_field.dart';"),
      );
      expect(
        File(fx.path('ui/lib/inputs/pin_form_field.dart')).existsSync(),
        isTrue,
        reason: 'the import has to resolve to a file that exists',
      );
    });

    test('it builds the class that file declares, with its arguments to '
        'come', () async {
      final source = await connect([
        'add-widget',
        'x_axis_label',
        '--dir',
        'labels',
      ], 'x_axis_label');
      expect(
        fx.read('ui/lib/labels/x_axis_label.dart'),
        contains('class XAxisLabel extends'),
      );
      expect(source, contains('builder: (context, vm) => XAxisLabel('));
      expect(source, isNot(contains('const XAxisLabel(')));
      expect(source, contains('TODO(frx)'));
      expect(source, contains('class XAxisLabelConnector extends'));
    });

    test('with no such widget it refuses, and says how to make one', () async {
      final r = await runInProcess(fx, ['add-connector', 'avatar']);
      expect(r.exitCode, 70);
      expect(r.stderr, contains('frx add-widget avatar'));
      expect(
        File(fx.path('app/lib/connectors/avatar_connector.dart')).existsSync(),
        isFalse,
      );
    });

    test('a name two widgets answer to is a usage error that says how to '
        'pick one', () async {
      for (final args in [
        ['add-widget', 'pin', '--dir', 'inputs', '--kind', 'field'],
        ['add-widget', 'pin', '--dir', 'badges'],
      ]) {
        expect((await runInProcess(fx, [...args, '--no-format'])).exitCode, 0);
      }
      // `Pin` is the view's own class and the field's stem, so no spelling of
      // the name reaches the view alone: the refusal has to offer the paths.
      for (final name in ['pin', 'Pin']) {
        final r = await runInProcess(fx, ['add-connector', name]);
        expect(r.exitCode, 64, reason: name);
        expect(r.stderr, contains('ui/lib/inputs/pin_form_field.dart'));
        expect(r.stderr, contains('ui/lib/badges/pin.dart'));
        expect(r.stderr, contains('frx add-connector badges/pin'));
        expect(r.stderr, contains('frx add-connector inputs/pin_form_field'));
      }

      final byPath = await runInProcess(fx, [
        'add-connector',
        'badges/pin',
        '--no-format',
      ]);
      expect(byPath.exitCode, 0, reason: byPath.stderr);
      final source = fx.read('app/lib/connectors/pin_connector.dart');
      expect(source, contains("import 'package:ui/badges/pin.dart';"));
      expect(source, contains('builder: (context, vm) => Pin('));
    });

    test('the same file in two folders is picked by its path', () async {
      for (final dir in ['badges', 'cards']) {
        final w = await runInProcess(fx, [
          'add-widget',
          'pin',
          '--dir',
          dir,
          '--no-format',
        ]);
        expect(w.exitCode, 0, reason: w.stderr);
      }
      final r = await runInProcess(fx, ['add-connector', 'Pin']);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('frx add-connector cards/pin'));

      final byPath = await runInProcess(fx, [
        'add-connector',
        'ui/lib/cards/pin.dart',
        '--no-format',
      ]);
      expect(byPath.exitCode, 0, reason: byPath.stderr);
      expect(
        fx.read('app/lib/connectors/pin_connector.dart'),
        contains("import 'package:ui/cards/pin.dart';"),
      );
    });

    test('a path to nothing is refused', () async {
      final r = await runInProcess(fx, ['add-connector', 'cards/nope']);
      expect(r.exitCode, 70);
      expect(r.stderr, contains('ui/lib/cards/nope.dart'));
    });

    test('it builds the class the file declares, found by that class or by '
        'the file', () async {
      // The template's own container: its file name has a typo its class
      // does not, and a connector built from the file name called a class
      // nobody wrote.
      fx.put('ui/lib/containers/auth_from_container.dart', '''
import 'package:flutter/material.dart';

class AuthFormContainer extends StatelessWidget {
  const AuthFormContainer({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

class _Content extends StatelessWidget {
  const _Content();

  @override
  Widget build(BuildContext context) => const SizedBox();
}
''');
      for (final (name, connector) in const [
        ('auth_from_container', 'auth_from_container'),
        ('AuthFormContainer', 'auth_form_container'),
        ('containers/auth_from_container', 'auth_form_container'),
      ]) {
        final r = await runInProcess(fx, [
          'add-connector',
          name,
          '--no-format',
          '--force',
        ]);
        expect(r.exitCode, 0, reason: '$name: ${r.stderr}');
        final source = fx.read(
          'app/lib/connectors/${connector}_connector.dart',
        );
        expect(
          source,
          contains('builder: (context, vm) => AuthFormContainer('),
          reason: name,
        );
        expect(
          source,
          contains("import 'package:ui/containers/auth_from_container.dart';"),
        );
      }
    });

    test('a widget is found by the class a one-letter word is in', () async {
      final w = await runInProcess(fx, [
        'add-widget',
        'x_axis_label',
        '--dir',
        'labels',
        '--no-format',
      ]);
      expect(w.exitCode, 0, reason: w.stderr);
      final r = await runInProcess(fx, [
        'add-connector',
        'XAxisLabel',
        '--no-format',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        fx.read('app/lib/connectors/x_axis_label_connector.dart'),
        contains('builder: (context, vm) => XAxisLabel('),
      );
    });
  });

  group("add-substate refuses a name an action's member already has", () {
    // The substate's getter lands on `Selectors`, which every action mixes in
    // through `Action`: a member of the same name in any action overrides it
    // with another type, and the analyzer refuses every such action at once.
    Future<Ran> add(String name, [List<String> extra = const []]) =>
        runInProcess(fx, ['add-substate', name, ...extra, '--no-format']);

    test('value, the payload every setter takes', () async {
      final r = await add('value');
      expect(r.exitCode, 64);
      expect(r.stderr, contains('"value"'));
      expect(fx.file('business/lib/redux/value').existsSync(), isFalse);
    });

    test("async_redux's own members", () async {
      for (final name in ['store', 'dispatch', 'status', 'connector']) {
        final r = await add(name);
        expect(r.exitCode, 64, reason: name);
      }
    });

    test('a member a project action declares', () async {
      fx.put('business/lib/redux/language/actions/set_language_action.dart', '''
import '../../app_state.dart';
import '../../common/action.dart';

class SetLanguageAction extends Action {
  SetLanguageAction(this.locale);

  final String locale;

  @override
  AppState reduce() => state.copyWith.language(locale: locale);
}
''');
      final r = await add('locale');
      expect(r.exitCode, 64);
      expect(r.stderr, contains('SetLanguageAction.locale'));
    });

    test('but not a name only a setter of its own would have held', () async {
      // `query` was the search kind's payload; it is `value` now.
      final r = await add('query', ['-k', 'search']);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        fx.read('business/lib/redux/query/actions/set_query_action.dart'),
        contains('final String value;'),
      );
    });
  });

  group('add-substate guards the folder, not the files', () {
    // A substate is regenerated as a unit, so its guard is on the directory
    // rather than on each file the write engine checks — a different guard,
    // reaching the same exit code the editor retries on, and tested by nobody.
    setUp(() async {
      expect(
        (await runInProcess(fx, [
          'add-substate',
          'cart',
          '--no-format',
        ])).exitCode,
        0,
      );
    });

    test(
      'a second run refuses at 70, and --force replaces the folder',
      () async {
        final again = await runInProcess(fx, [
          'add-substate',
          'cart',
          '--no-format',
        ]);
        expect(again.exitCode, 70);
        expect(again.stderr, contains('already exists'));
        expect(again.stderr, contains('--force'));

        final forced = await runInProcess(fx, [
          'add-substate',
          'cart',
          '--kind',
          'table',
          '--force',
          '--no-format',
        ]);
        expect(forced.exitCode, 0, reason: forced.stderr);
        // The folder is replaced, not merged: the value kind's setter must not
        // survive into a table-kind substate.
        expect(
          fx
              .file('business/lib/redux/cart/actions/set_value_action.dart')
              .existsSync(),
          isFalse,
        );
      },
    );

    test(
      'a dry run over an existing folder shows the plan and refuses as the '
      'run would; with --force it previews the overwrite',
      () async {
        // A preview that passed what the run then refused was a promise the
        // command did not keep.
        final planned = await runInProcess(fx, [
          'add-substate',
          'cart',
          '--dry-run',
        ]);
        expect(planned.exitCode, 70);
        expect(planned.stdout, contains('✗ already exists'));
        expect(planned.stderr, contains('--force'));

        final forced = await runInProcess(fx, [
          'add-substate',
          'cart',
          '--dry-run',
          '--force',
        ]);
        expect(forced.exitCode, 0, reason: forced.stderr);
        expect(forced.stdout, contains('overwrite'));
      },
    );
  });

  group('exit codes are the contract the editor reads', () {
    // scaffold.ts retries with --force on 70, and artifact.ts distinguishes 64
    // from a real failure. Both would misbehave silently if these moved.
    test('70 means "it is already there"', () async {
      expect((await runInProcess(fx, ['add-service', 'clock'])).exitCode, 0);
      expect((await runInProcess(fx, ['add-service', 'clock'])).exitCode, 70);
    });

    test('64 means "you used it wrong"', () async {
      expect((await runInProcess(fx, ['add-service'])).exitCode, 64);
      expect((await runInProcess(fx, ['add-field', 'log_in'])).exitCode, 64);
    });

    test('a usage error explains itself on stderr, not stdout', () async {
      // `--json` consumers parse stdout; a diagnostic mixed into it breaks the
      // parse rather than being reported.
      final r = await runInProcess(fx, ['add-service']);
      expect(r.stderr, isNotEmpty);
      expect(r.stdout, isEmpty);
    });
  });

  group('the in-process runner matches the real binary', () {
    // The sink is a test double, and this repo's recurring failure is a double
    // that behaves differently from the thing it stands for — the QuickPick
    // stub that fired synchronously, the fixture router that could not have
    // produced the route names it asserted. So: run the same command both
    // ways and require the same answer. The one subprocess in this file, and
    // the point of it: the other side of the comparison is the real binary.
    for (final args in [
      ['list-substates'],
      ['list-substates', '--json'],
      ['list-routes', '--json'],
      ['list-mixins', '--json'],
      ['graph', '--json'],
      ['which', 'LogInRoute', '--json'],
    ]) {
      test(args.join(' '), () async {
        final inProc = await runInProcess(fx, args);
        final subProc = await runFrx(fx, args);
        expect(inProc.exitCode, subProc.exitCode);
        expect(inProc.stdout, subProc.stdout as String);
        expect(inProc.stderr, subProc.stderr as String);
      });
    }

    test('a usage error too, including which stream it lands on', () async {
      final inProc = await runInProcess(fx, ['add-service']);
      final subProc = await runFrx(fx, ['add-service']);
      expect(inProc.exitCode, subProc.exitCode);
      expect(inProc.stdout, subProc.stdout as String);
      expect(inProc.stderr, subProc.stderr as String);
    });
  });
}
