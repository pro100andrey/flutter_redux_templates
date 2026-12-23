import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/audit/checks.dart';
import 'package:tools/src/audit/finding.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/commands/doctor_repair.dart';
import 'package:tools/src/skills/skill_gen.dart';
import 'package:tools/src/util/console.dart';
import 'package:tools/src/util/version.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `frx doctor --json` tags each finding with the remedy `--fix` would apply,
/// so the editor can offer a quick-fix.
void main() {
  final fx = useFixture();

  Future<List<Map<String, dynamic>>> findings() async {
    final res = await runInProcess(fx, ['doctor', '--json']);
    final parsed = jsonDecode(res.stdout) as Map<String, dynamic>;
    return (parsed['findings'] as List).cast<Map<String, dynamic>>();
  }

  /// build_runner cannot run in a fixture, so its output is stood in. With no
  /// part missing, `--fix` has only the orphan to act on — and spawns no
  /// build_runner, whose inherited stdio would land in the test runner's
  /// output rather than in the result.
  void standInGeneratedParts() {
    for (final source in [
      'business/lib/redux/app_state.dart',
      'business/lib/redux/connectivity/models/connectivity_state.dart',
      'business/lib/redux/log_in/models/log_in_state.dart',
    ]) {
      fx.put(
        source.replaceFirst('.dart', '.freezed.dart'),
        "part of '${p.basename(source)}';\n",
      );
    }
    fx.put(
      'app/lib/navigation/app_router.gr.dart',
      "part of 'app_router.dart';\n",
    );
  }

  test('a missing freezed part is fixable via build_runner', () async {
    // The fixture states declare `part '..._state.freezed.dart'` but those
    // generated files don't exist.
    final fs = await findings();
    expect(
      fs.any((f) => f['fix'] == 'build_runner'),
      isTrue,
      reason: fs.toString(),
    );
  });

  group('a substate folder AppState does not compose', () {
    // A state file and an action somebody wrote, whose type is not composed
    // into AppState. Dead or merely unwired is the one thing the audit cannot
    // tell, and `--fix` deleted all of it without a preview.
    void uncomposed() => fx
      ..put(
        'business/lib/redux/cart/models/cart_state.dart',
        'class CartState {}\n',
      )
      ..put(
        'business/lib/redux/cart/actions/add_item_action.dart',
        'class AddItemAction {}\n',
      );

    test('is reported with the way out, and carries no fix', () async {
      uncomposed();
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => '${f['message']}'.contains('redux/cart'),
        orElse: () => {},
      );
      expect(f['fix'], isNull, reason: fs.toString());
      expect(
        '${f['message']}',
        allOf(
          contains('CartState is not composed into AppState'),
          contains('frx remove cart --kind substate'),
        ),
      );
    });

    test('survives a --fix that has something else to repair', () async {
      uncomposed();
      standInGeneratedParts();
      // Something fixable beside it, so the repair really runs.
      Directory(
        fx.path('business/lib/redux/scrap/models'),
      ).createSync(recursive: true);

      final res = await runInProcess(fx, ['doctor', '--fix']);
      expect(res.stdout, contains('removed orphan redux/scrap'));
      expect(
        fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
        isTrue,
        reason: res.stdout,
      );
      expect(
        fx
            .file('business/lib/redux/cart/actions/add_item_action.dart')
            .existsSync(),
        isTrue,
      );
    });

    test('is refused by the repair itself, when handed one', () async {
      uncomposed();
      final captured = CapturedConsole();
      await withConsole(
        captured,
        () => repair(
          FrxWorkspace(fx.root),
          const [OrphanFix('cart')],
          skillGen: SkillGen(FrxRunner().visibleCommands),
        ),
      );
      expect(
        fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
        isTrue,
      );
      expect(
        captured.errors,
        allOf(contains('redux/cart'), contains('not repaired')),
      );
    });
  });

  group('a folder AppState still composes is never an orphan', () {
    // The slice's files emptied out by hand while AppState, the facade and
    // the change log still compose it. The orphan repair unwired all three —
    // a live slot, stripped behind a line that said "removed orphan".
    const store = '''
class _StateChangeObserver {
  void observe(AppState prev, AppState next) {
    pending.changed = <String>[
      if (prev.logIn != next.logIn) 'logIn',
    ];
  }
}
''';

    void emptiedLogIn() {
      standInGeneratedParts();
      fx.put('business/lib/redux/store.dart', store);
      fx.file('business/lib/redux/log_in/models/log_in_state.dart')
        ..deleteSync()
        ..parent.listSync().whereType<File>().forEach((f) => f.deleteSync());
    }

    test(
      'an emptied one carries no fix, and --fix leaves its wiring',
      () async {
        emptiedLogIn();
        final appState = fx.read('business/lib/redux/app_state.dart');
        final selectors = fx.read('business/lib/redux/selectors.dart');

        final fs = await findings();
        expect(
          fs.where((f) => f['fix'] == 'orphan'),
          isEmpty,
          reason: fs.toString(),
        );
        expect(
          fs.any(
            (f) => '${f['message']}'.contains('AppState.logIn (LogInState)'),
          ),
          isTrue,
          reason: 'the missing state class is what is reported',
        );

        await runInProcess(fx, ['doctor', '--fix']);
        expect(fx.read('business/lib/redux/app_state.dart'), appState);
        expect(fx.read('business/lib/redux/selectors.dart'), selectors);
        expect(fx.read('business/lib/redux/store.dart'), store);
      },
    );

    test('nor is it one the repair will take when handed it', () async {
      emptiedLogIn();
      final appState = fx.read('business/lib/redux/app_state.dart');
      final selectors = fx.read('business/lib/redux/selectors.dart');

      final captured = CapturedConsole();
      await withConsole(
        captured,
        () => repair(
          FrxWorkspace(fx.root),
          const [OrphanFix('log_in')],
          skillGen: SkillGen(FrxRunner().visibleCommands),
        ),
      );
      expect(captured.errors, contains('AppState still composes it'));
      expect(fx.read('business/lib/redux/app_state.dart'), appState);
      expect(fx.read('business/lib/redux/selectors.dart'), selectors);
      expect(fx.read('business/lib/redux/store.dart'), store);
      expect(
        Directory(fx.path('business/lib/redux/log_in')).existsSync(),
        isTrue,
      );
    });

    test('composed by name under another type, it is live', () async {
      // `required SessionState logIn` composes `log_in/` by its field's name
      // though the folder's `LogInState` is wired nowhere. The orphan check
      // went by type alone, and the repair then unwired `logIn` by name —
      // the live slot.
      standInGeneratedParts();
      final appState = fx.file('business/lib/redux/app_state.dart');
      appState.writeAsStringSync(
        appState
            .readAsStringSync()
            .replaceFirst('LogInState logIn', 'SessionState logIn')
            .replaceFirst('logIn: LogInState()', 'logIn: SessionState()'),
      );
      final wired = appState.readAsStringSync();

      final fs = await findings();
      expect(
        fs.where((f) => f['fix'] == 'orphan'),
        isEmpty,
        reason: fs.toString(),
      );
      await runInProcess(fx, ['doctor', '--fix']);
      expect(appState.readAsStringSync(), wired);
    });

    test('composed by type under another field name, it is live', () async {
      // `required LogInState session` composes `log_in/` by its type; its
      // folder name matches no field, and it is live all the same.
      standInGeneratedParts();
      final appState = fx.file('business/lib/redux/app_state.dart');
      appState.writeAsStringSync(
        appState
            .readAsStringSync()
            .replaceFirst('LogInState logIn', 'LogInState session')
            .replaceFirst('logIn: LogInState()', 'session: LogInState()'),
      );
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('redux/log_in')),
        isEmpty,
        reason: fs.toString(),
      );
    });
  });

  test(
    '--fix unwires an orphan the way remove does, change log included',
    () async {
      // Taken out of AppState by hand, and its sources with it: build_runner
      // output, its facade block and its change-log line are what is left.
      fx
        ..put(
          'business/lib/redux/ghost/models/ghost_state.freezed.dart',
          "part of 'ghost_state.dart';\n",
        )
        ..put('business/lib/redux/store.dart', '''
class _StateChangeObserver {
  void observe(AppState prev, AppState next) {
    pending.changed = <String>[
      if (prev.connectivity != next.connectivity) 'connectivity',
      if (prev.ghost != next.ghost) 'ghost',
    ];
  }
}
''');
      final selectors = fx.file('business/lib/redux/selectors.dart');
      selectors.writeAsStringSync(
        '${selectors.readAsStringSync().replaceFirst(
          'SelectLogIn get logIn',
          'SelectGhost get ghost => SelectGhost(state);\n'
              '  SelectLogIn get logIn',
        )}\n'
        'extension type SelectGhost(AppState _state) {}\n',
      );
      standInGeneratedParts();

      final res = await runInProcess(fx, ['doctor', '--fix']);
      expect(
        Directory(fx.path('business/lib/redux/ghost')).existsSync(),
        isFalse,
        reason: res.stdout,
      );
      expect(selectors.readAsStringSync(), isNot(contains('Ghost')));
      final store = fx.read('business/lib/redux/store.dart');
      expect(store, isNot(contains('ghost')));
      expect(store, contains("'connectivity'"));
      expect(
        res.stdout,
        allOf(contains('Selectors'), contains('Store')),
        reason: "an edit to somebody else's file is said, not implied",
      );
    },
  );

  test('report-only findings carry a null fix', () async {
    // Route with no connector: HomeRoute is registered; delete its connector.
    fx.file('app/lib/connectors/home_page_connector.dart').deleteSync();
    final fs = await findings();
    final routeFinding = fs.firstWhere(
      (f) => '${f['message']}'.contains('HomeRoute'),
      orElse: () => {},
    );
    expect(routeFinding['fix'], isNull);
  });

  group('a finding about a declaration says where', () {
    // Every finding used to reach the editor on line 1: the file was all it
    // carried, and the Problems panel put the squiggle at the top of a
    // four-hundred-line router. The trees the checks read had the offsets.
    test('a route with no connector is anchored on its AutoRoute', () async {
      fx.file('app/lib/connectors/home_page_connector.dart').deleteSync();
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => '${f['message']}'.contains('HomeRoute'),
        orElse: () => {},
      );
      expect(
        '${f['file']}',
        endsWith('app_router.dart'),
        reason: fs.toString(),
      );
      final source = fx.read('app/lib/navigation/app_router.dart');
      final lines = source.split('\n');
      expect(f['line'], isA<int>());
      expect(
        lines[(f['line'] as int) - 1],
        contains('HomeRoute.page'),
        reason: 'the line named is the registration, not the file top',
      );
      expect(f['column'], greaterThanOrEqualTo(1));
    });

    test(
      'an unregistered connector in a subfolder is named where it is',
      () async {
        // The sweep is recursive and the message was built from the basename:
        // `connectors/zed_page_connector.dart`, a file that is not there.
        fx.put(
          'app/lib/connectors/auth/zed_page_connector.dart',
          '@RoutePage()\nclass ZedPageConnector {}\n',
        );
        final fs = await findings();
        final f = fs.firstWhere(
          (f) => '${f['message']}'.contains('ZedRoute'),
          orElse: () => {},
        );
        final moved = p.join('app', 'lib', 'connectors', 'auth');
        expect(
          '${f['message']}',
          startsWith('${p.join(moved, 'zed_page_connector.dart')} — '),
          reason: fs.toString(),
        );
      },
    );

    test('a finding about a whole file carries no line', () async {
      // The freezed part is missing: there is no line in the state file that
      // the finding is about, and a made-up `1` would read as one.
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => f['fix'] == 'build_runner',
        orElse: () => {},
      );
      expect(f, isNotEmpty, reason: fs.toString());
      expect(f.containsKey('line'), isFalse);
      expect(f.containsKey('column'), isFalse);
    });

    test('the human report appends path:line for an anchored one', () async {
      fx.file('app/lib/connectors/home_page_connector.dart').deleteSync();
      final res = await runInProcess(fx, ['doctor']);
      final router = p.join('app', 'lib', 'navigation', 'app_router.dart');
      expect(
        res.stdout,
        matches(RegExp('HomeRoute.*\\(${RegExp.escape(router)}:\\d+:\\d+\\)')),
      );
    });
  });

  group('.frxrc pins the project to a version', () {
    /// A tree whose generated files are all stale, pinned to [version].
    Future<void> staleTreePinnedTo(String version) async {
      final skills = await runInProcess(fx, ['update-skills', '--no-format']);
      expect(skills.exitCode, 0, reason: skills.stderr);
      final docs = await runInProcess(fx, ['flow', '--md']);
      expect(docs.exitCode, 0, reason: docs.stderr);
      fx
        ..put('.claude/skills/frx-doctor/SKILL.md', 'stale\n')
        ..put('docs/flows/README.md', 'stale\n')
        ..put('.frxrc', '{"frx": "$version"}');
    }

    bool about(Map<String, dynamic> f, String what) =>
        '${f['message']}'.contains(what);

    test('this version: nothing said, and its output is checked', () async {
      await staleTreePinnedTo(frxVersion);
      final fs = await findings();
      expect(fs.where((f) => about(f, '.frxrc pins')), isEmpty);
      expect(fs.where((f) => about(f, '.claude/skills/ is not')), isNotEmpty);
      expect(fs.where((f) => f['fix'] == 'flow-docs'), isNotEmpty);
    });

    test('a `v` before the number is the same version', () async {
      await staleTreePinnedTo('v$frxVersion');
      final fs = await findings();
      expect(fs.where((f) => about(f, '.frxrc pins')), isEmpty);
    });

    test('another: said first, and what it generates is not judged', () async {
      await staleTreePinnedTo('99.0.0');
      final fs = await findings();
      expect(fs.first['severity'], 'error');
      expect(fs.first['message'], contains('.frxrc pins the project to 99.0'));
      expect(fs.first['message'], contains('frx upgrade --version 99.0.0'));
      expect(fs.first['file'], fx.path('.frxrc'));
      expect(fs.where((f) => f['fix'] == 'skills'), isEmpty);
      expect(fs.where((f) => f['fix'] == 'flow-docs'), isEmpty);
    });

    test('only the newer frx is offered to move the pin', () async {
      await staleTreePinnedTo('99.0.0');
      expect(
        (await findings()).first['message'],
        isNot(contains('change the')),
      );
      await staleTreePinnedTo('0.0.1');
      expect((await findings()).first['message'], contains('change the pin'));
    });

    test('a write leaves docs/flows to the pinned version', () async {
      await staleTreePinnedTo('99.0.0');
      final res = await runInProcess(fx, [
        'add-field',
        'log_in',
        'attempts:int?',
        '--no-format',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(res.stderr, contains('docs/flows not refreshed'));
      expect(fx.read('docs/flows/README.md'), 'stale\n');
    });
  });

  group('a stale skills tree names the remedy that fits', () {
    // The tree and the binary can disagree three ways, and the two commands
    // that close the gap point in opposite directions. The finding used to
    // say "written by X" and leave the choice to the reader — and for the case
    // where both said the same version it read as a contradiction.
    Future<String> staleTreeWrittenBy(String version) async {
      final wrote = await runInProcess(fx, ['update-skills', '--no-format']);
      expect(wrote.exitCode, 0, reason: wrote.stderr);
      fx
          .file('.claude/skills/frx-doctor/SKILL.md')
          .writeAsStringSync('stale\n');
      final manifest = fx.file('.claude/skills/.frx-owned');
      manifest.writeAsStringSync(
        manifest.readAsStringSync().replaceFirst(
          RegExp(r'^version: .*$', multiLine: true),
          'version: $version',
        ),
      );
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => '${f['message']}'.contains('.claude/skills/'),
        orElse: () => {},
      );
      expect(f, isNotEmpty, reason: fs.toString());
      return f['message'] as String;
    }

    test('written by an older frx: update-skills', () async {
      final message = await staleTreeWrittenBy('0.0.1');
      expect(message, contains('frx update-skills'));
      expect(message, isNot(contains('frx upgrade')));
    });

    test('written by a newer frx: upgrade', () async {
      final message = await staleTreeWrittenBy('99.0.0');
      expect(message, contains('frx upgrade'));
      expect(message, contains('newer than this'));
    });

    test(
      'written by another build of the same version: both, and why',
      () async {
        final message = await staleTreeWrittenBy(frxVersion);
        expect(message, contains('build between releases'));
        expect(message, contains('frx update-skills'));
        expect(message, contains('frx upgrade'));
      },
    );
  });

  test('--json carries no process-state finding', () async {
    // Every other finding is a function of the file tree, which is why the
    // editor re-audits on file events. A finding about a running process
    // appears and vanishes with no file changing, so the status chip would
    // keep showing it long after it stopped being true — as it did.
    final res = await runInProcess(fx, ['doctor', '--json']);
    expect(res.stdout, isNot(contains('build_runner watch')));
  });

  /// The state file is the only evidence a folder under `redux/` is a substate.
  /// Once it is gone the folder was invisible to the orphan check *and*
  /// undeletable by `remove`, whose guard keys on the same file — so it sat
  /// there, untracked by git and reported by nothing.
  group('a substate folder whose state file is gone', () {
    Directory carcass(String name, {List<String> holding = const []}) {
      final dir = Directory(fx.path('business/lib/redux/$name'));
      for (final sub in ['models', 'actions']) {
        Directory(p.join(dir.path, sub)).createSync(recursive: true);
      }
      for (final f in holding) {
        fx.put('business/lib/redux/$name/$f', '// left behind\n');
      }
      return dir;
    }

    test('an empty one is reported and is fixable', () async {
      carcass('my_profile');
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => '${f['message']}'.contains('my_profile'),
        orElse: () => {},
      );
      expect(f['severity'], 'warn', reason: fs.toString());
      expect(f['fix'], 'orphan');
      expect('${f['message']}', contains('empty artifact folder'));
      // Nothing on disk to squiggle — `--fix` is the only way to act on it.
      expect(f['file'], isNull);
    });

    test('--fix takes the whole branch away', () async {
      final dir = carcass('my_profile');
      standInGeneratedParts();
      final res = await runInProcess(fx, ['doctor', '--fix']);
      expect(dir.existsSync(), isFalse, reason: res.stdout);
      expect(
        (await findings()).any((f) => '${f['message']}'.contains('my_profile')),
        isFalse,
      );
    });

    test(
      'one still holding a file is reported but never auto-deleted',
      () async {
        // Deleting somebody's leftover action is the decision a fix must not
        // make: the same reason a placement finding carries none.
        final dir = carcass(
          'my_profile',
          holding: ['actions/set_name_action.dart'],
        );
        final fs = await findings();
        final f = fs.firstWhere(
          (f) => '${f['message']}'.contains('my_profile'),
          orElse: () => {},
        );
        expect(f['fix'], isNull, reason: fs.toString());
        expect('${f['message']}', contains('1 file(s) remain'));
        expect('${f['file']}', endsWith('set_name_action.dart'));

        // An empty carcass beside it, so `--fix` has a remedy to apply and
        // the repair really runs: with every part stood in and nothing else
        // fixable, it stopped at "nothing here is auto-fixable" and this
        // half passed without the repair ever being asked.
        final empty = carcass('scrap');
        standInGeneratedParts();
        final res = await runInProcess(fx, ['doctor', '--fix']);
        expect(res.stdout, contains('removed orphan redux/scrap'));
        expect(empty.existsSync(), isFalse);
        expect(
          dir.existsSync(),
          isTrue,
          reason: 'the fix must leave code alone',
        );

        // And the repair's own guard, for a caller that hands it the folder.
        final captured = CapturedConsole();
        await withConsole(
          captured,
          () => repair(
            FrxWorkspace(fx.root),
            const [OrphanFix('my_profile')],
            skillGen: SkillGen(FrxRunner().visibleCommands),
          ),
        );
        expect(captured.errors, contains('set_name_action.dart'));
        expect(
          fx
              .file(
                'business/lib/redux/my_profile/actions/'
                'set_name_action.dart',
              )
              .existsSync(),
          isTrue,
        );
      },
    );

    test('one holding only build_runner output is fixable', () async {
      final dir = carcass(
        'my_profile',
        holding: ['models/my_profile_state.freezed.dart'],
      );
      final fs = await findings();
      final f = fs.firstWhere(
        (f) => '${f['message']}'.contains('my_profile'),
        orElse: () => {},
      );
      expect(f['fix'], 'orphan', reason: fs.toString());
      expect('${f['message']}', contains('only build_runner output'));

      standInGeneratedParts();
      await runInProcess(fx, ['doctor', '--fix']);
      expect(dir.existsSync(), isFalse);
    });

    test(
      'one frx cannot name is removed, and stops nothing after it',
      () async {
        // `_scratch` spells no substate, and the repair parsed it for the
        // unwiring: a FormatException that exited 255 and skipped every remedy
        // after it, and the re-check.
        final scratch = carcass('_scratch');
        final after = carcass('my_profile');
        standInGeneratedParts();

        final res = await runInProcess(fx, ['doctor', '--fix']);
        expect(res.exitCode, 0, reason: res.stderr);
        expect(scratch.existsSync(), isFalse);
        expect(after.existsSync(), isFalse);
        expect(res.stdout, contains('Re-checking'));
      },
    );

    test('one remedy that refuses does not stop the others', () async {
      final kept = carcass('my_profile', holding: ['actions/a_action.dart']);
      final empty = carcass('scrap');
      final captured = CapturedConsole();
      await withConsole(
        captured,
        () => repair(
          FrxWorkspace(fx.root),
          const [OrphanFix('my_profile'), OrphanFix('scrap')],
          skillGen: SkillGen(FrxRunner().visibleCommands),
        ),
      );
      expect(kept.existsSync(), isTrue);
      expect(empty.existsSync(), isFalse, reason: captured.errors);
    });

    test('a folder that is not a substate is left alone', () async {
      // `common/`, `models/` and `services/` are shared, hold no state file by
      // design, and must never be read as a carcass — let alone deleted.
      for (final shared in ['common', 'models', 'services']) {
        Directory(
          fx.path('business/lib/redux/$shared'),
        ).createSync(recursive: true);
      }
      final fs = await findings();
      for (final shared in ['common', 'models', 'services']) {
        expect(
          fs.every((f) => !'${f['message']}'.contains('redux/$shared')),
          isTrue,
          reason: fs.toString(),
        );
      }
    });

    test('a wired substate is not a carcass', () async {
      // The regression that would matter most: the check runs on every folder
      // the orphan scan walks, so a healthy one must stay silent.
      final fs = await findings();
      expect(
        fs.every((f) => !'${f['message']}'.contains('artifact folder')),
        isTrue,
        reason: fs.toString(),
      );
    });
  });

  group('a WaitingAction whose cleanup never runs', () {
    // Measured on a real store before any of this was written: an action
    // `with WaitingAction, NonReentrant` finished and
    // `isWaitingForType<T>()` stayed true for the rest of the session — a
    // permanently disabled button, from a clause the analyzer is happy with.
    // Nothing in Dart, in async_redux or in the audit said a word.
    //
    // async_redux 28.3.1 made every `after()` it declares chain to `super`,
    // so no catalogue mixin ends the chain today and the first half of the
    // check has nothing to report; what it reads is the catalogue, which the
    // catalogue test keeps true to the package. The second half — an action's
    // own hook without `super` — is as live as it was.

    /// A `common/action.dart` whose `WaitingAction` behaves as the template's
    /// does: cleans up, and passes the chain on.
    void writeChainingBase() {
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
''');
    }

    void writeAction(String withClause) {
      fx.put(
        'business/lib/redux/theme/actions/load_theme_action.dart',
        'class LoadThemeAction extends Action with $withClause {\n'
            '  @override\n'
            '  Future<AppState?> reduce() async => null;\n'
            '}\n',
      );
    }

    test(
      'a mixin that chains after() placed after it is not reported',
      () async {
        // The very clause the group is named for. It was reported as an error
        // while `NonReentrant.after()` returned without `super.after()`; since
        // 28.3.1 it chains, the catalogue says so, and a finding here would be
        // the audit asserting a hazard the package no longer has.
        writeChainingBase();
        writeAction('WaitingAction, NonReentrant');
        final fs = await findings();
        expect(
          fs.where((f) => '${f['message']}'.contains('after WaitingAction')),
          isEmpty,
          reason: fs.toString(),
        );
      },
    );

    test('the order add-action emits is not reported', () async {
      writeChainingBase();
      writeAction('NonReentrant, WaitingAction');
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('WaitingAction')),
        isEmpty,
        reason: fs.toString(),
      );
    });

    test('BlockingAction after WaitingAction is not reported', () async {
      // Required by Dart — `mixin BlockingAction on WaitingAction` — and
      // harmless: it declares no `after()`, so it ends nothing. A check that
      // read the rule as "WaitingAction must be last" would report every
      // blocking action in the template.
      writeChainingBase();
      writeAction('WaitingAction, BlockingAction');
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('LoadThemeAction')),
        isEmpty,
        reason: fs.toString(),
      );
    });

    test('an action that writes its own after() is reported', () async {
      // No ordering involved: the clause is right and the base mixin chains.
      // A class member beats the whole `with` clause, so this `after()` is the
      // only one Dart runs — measured, the barrier stays up for good.
      writeChainingBase();
      fx.put(
        'business/lib/redux/theme/actions/load_theme_action.dart',
        'class LoadThemeAction extends Action '
            'with NonReentrant, WaitingAction {\n'
            '  @override\n'
            '  void after() {}\n'
            '}\n',
      );
      final fs = await findings();
      expect(
        fs.any(
          (f) =>
              '${f['message']}'.contains(
                'LoadThemeAction overrides after() without calling '
                'super.after()',
              ) &&
              f['severity'] == 'error',
        ),
        isTrue,
        reason: fs.toString(),
      );
    });

    test('an action whose own hook chains is not reported', () async {
      writeChainingBase();
      fx.put(
        'business/lib/redux/theme/actions/load_theme_action.dart',
        'class LoadThemeAction extends Action '
            'with NonReentrant, WaitingAction {\n'
            '  @override\n'
            '  void after() => super.after();\n'
            '}\n',
      );
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('LoadThemeAction')),
        isEmpty,
        reason: fs.toString(),
      );
    });

    test('an action with no WaitingAction is reported too', () async {
      // Where this rule started was `WaitingAction`, and stopping there left
      // the same defect unreported one mixin over: `NonReentrant` releases its
      // key in `after()`, so an action that writes a bare `after()` leaks the
      // key that stops it ever being dispatched again. No barrier involved.
      writeChainingBase();
      fx.put(
        'business/lib/redux/theme/actions/load_theme_action.dart',
        'class LoadThemeAction extends Action with NonReentrant {\n'
            '  @override\n'
            '  void after() {}\n'
            '}\n',
      );
      final fs = await findings();
      expect(
        fs.any(
          (f) => '${f['message']}'.contains(
            'LoadThemeAction overrides after() without calling super.after(), '
            'which ends the chain ahead of its own mixins: NonReentrant',
          ),
        ),
        isTrue,
        reason: fs.toString(),
      );
    });

    test('an action whose mixins own no such hook is left alone', () async {
      // `Retry` works through `wrapReduce`, so there is no `after()` chain for
      // the class to end and nothing to report. A rule that fired on any
      // override would report every action that legitimately writes one.
      writeChainingBase();
      fx.put(
        'business/lib/redux/theme/actions/load_theme_action.dart',
        'class LoadThemeAction extends Action with Retry {\n'
            '  @override\n'
            '  void after() {}\n'
            '}\n',
      );
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('LoadThemeAction')),
        isEmpty,
        reason: fs.toString(),
      );
    });

    test('a base mixin that swallows the chain is reported', () async {
      // The other half, and the one frx cannot fix by generating differently:
      // `add-action` puts WaitingAction last, which is only correct while the
      // project's own WaitingAction passes the chain on.
      fx.put('business/lib/redux/common/action.dart', '''
mixin WaitingAction on ReduxAction<AppState> {
  @override
  void after() => dispatchSync(WaitAction.remove(this));
}
''');
      final fs = await findings();
      expect(
        fs.any(
          (f) =>
              '${f['message']}'.contains(
                'WaitingAction.after() does not call super.after()',
              ) &&
              f['severity'] == 'error',
        ),
        isTrue,
        reason: fs.toString(),
      );
    });
  });

  group('two spellings of one selector', () {
    test('two getters with one body are reported', () async {
      // What `add-selector` declining a taken name leaves behind: it refuses to
      // overwrite, says so, and the reader gets added by hand under another
      // name. Both are then correct, and together they are one fact spelled
      // twice — which nothing recorded, so nothing said.
      fx
          .file('business/lib/redux/selectors.dart')
          .writeAsStringSync(
            fx
                .read('business/lib/redux/selectors.dart')
                .replaceFirst(
                  'String? get email => _state.logIn.email;',
                  'String? get email => _state.logIn.email;\n'
                      '  String? get address => _state.logIn.email;',
                ),
          );
      final fs = await findings();
      expect(
        fs.any(
          (f) =>
              '${f['message']}'.contains('SelectLogIn') &&
              '${f['message']}'.contains('have the same body') &&
              f['severity'] == 'warn',
        ),
        isTrue,
        reason: fs.toString(),
      );
    });

    test('a facade with no duplicate is quiet', () async {
      final fs = await findings();
      expect(
        fs.where((f) => '${f['message']}'.contains('have the same body')),
        isEmpty,
        reason: fs.toString(),
      );
    });
  });

  group('an import of a project file that is gone', () {
    // `remove theme --kind substate` left the persistor, a connector and the
    // tests importing a deleted state file — seventeen analyzer errors — and
    // doctor, which the removal's closing line sends you to, said ✓.
    List<Finding> dangling() {
      final into = <Finding>[];
      checkDanglingImports(FrxWorkspace(fx.root), into);
      return into;
    }

    test('a relative and a package import are both reported', () {
      fx.file('business/lib/persistor.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "import 'redux/theme/models/theme_state.dart';\n"
          "import 'redux/app_state.dart';\n",
        );
      fx.file('app/test/x_test.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(
          "import 'package:business/redux/gone.dart';\n"
          "import 'package:flutter/material.dart';\n",
        );
      final found = dangling();
      expect(found.map((f) => f.message), [
        contains('"redux/theme/models/theme_state.dart"'),
        contains('"package:business/redux/gone.dart"'),
      ]);
      expect(found.first.line, 1);
    });

    test('a generated file not built yet is left to build_runner', () {
      fx.file('ui/lib/x.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync("import 'generated/assets.gen.dart';\n");
      expect(dangling(), isEmpty);
    });
  });

  group('a connector in a subfolder', () {
    List<Finding> routeFindings() {
      final into = <Finding>[];
      checkRoutesAndConnectors(FrxWorkspace(fx.root), into);
      return into;
    }

    test('is found through the router import that names it', () {
      // Moved into `connectors/auth/` with its imports fixed, it compiles and
      // `dart analyze` is clean; the flat path alone called it missing.
      final flat = fx.file('app/lib/connectors/home_page_connector.dart');
      fx.file('app/lib/connectors/auth/home_page_connector.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync(flat.readAsStringSync());
      flat.deleteSync();
      final router = fx.file('app/lib/navigation/app_router.dart');
      router.writeAsStringSync(
        router.readAsStringSync().replaceFirst(
          "'../connectors/home_page_connector.dart'",
          "'../connectors/auth/home_page_connector.dart'",
        ),
      );

      expect(
        routeFindings().map((f) => f.message),
        isNot(contains(contains('HomeRoute'))),
      );
    });

    test('and one the router does not import is still missing', () {
      fx.file('app/lib/connectors/home_page_connector.dart').deleteSync();
      expect(
        routeFindings().map((f) => f.message),
        contains(contains('Route HomeRoute has no')),
      );
    });
  });

  group('the registry', () {
    // The audit is a list it walks, so one check can be run — and read — on its
    // own. Before, every one of these answers cost a subprocess and arrived
    // mixed in with six other checks' findings.
    final skills = SkillGen(FrxRunner().visibleCommands);
    final checks = auditChecks(skills);
    Check checkNamed(String id) => checks.firstWhere((c) => c.id == id);

    test('a check runs on its own, reporting only its own findings', () {
      // Plant something a *different* check reports. Asserting on a tree where
      // the other checks are silent anyway proves nothing about isolation —
      // every finding would be the substate check's by default.
      fx.put(
        'business/lib/redux/log_in/stray.dart',
        'extension type SelectStray(AppState _s) {}\n',
      );
      final repo = FrxWorkspace(fx.root);

      bool mentionsStray(List<Finding> fs) =>
          fs.any((f) => f.message.contains('SelectStray'));

      final substatesOnly = <Finding>[];
      checkNamed('substates').run(repo, substatesOnly);
      final placementOnly = <Finding>[];
      checkNamed('placement').run(repo, placementOnly);

      expect(substatesOnly, isNotEmpty, reason: 'the fixture has substates');
      expect(mentionsStray(substatesOnly), isFalse);
      expect(mentionsStray(placementOnly), isTrue);
      expect(mentionsStray(audit(repo, skills: skills)), isTrue);
    });

    test('every check id is unique', () {
      expect(
        checks.map((c) => c.id).toSet(),
        hasLength(checks.length),
      );
    });

    test('only the process-state check is gated', () {
      // The gate exists because such a finding appears and vanishes with no
      // file changing, and the editor re-audits on file events. Anything else
      // acquiring the flag would silently vanish from `--json`.
      expect(checks.where((c) => c.needsProcessState).map((c) => c.id), [
        'orphaned-watch',
      ]);
    });

    test('a remedy names itself once', () {
      // The wire values the editor keys its quick-fixes on.
      expect(const BuildRunnerFix('business').id, 'build_runner');
      expect(const OrphanFix('log_in').id, 'orphan');
      expect(const FlowDocsFix().id, 'flow-docs');
    });
  });

  group('reading the tree once', () {
    // The audit used to walk app/lib, ui/lib and business/lib twice apiece —
    // once for ungenerated parts, once for the placement rules — and parse the
    // router three times: its own route check, plus readAuthArea and readRoutes
    // reached through the docs check.
    late SourceIndex ix;
    late FrxWorkspace repo;

    setUp(() {
      // What most of a project is, and the fixture has none of: files no rule
      // is about.
      for (final name in const ['tile', 'badge', 'panel']) {
        fx.put('ui/lib/widgets/$name.dart', '// $name\n');
      }
      ix = SourceIndex();
      repo = FrxWorkspace(fx.root);
      withSourceIndex(
        ix,
        () => audit(repo, skills: SkillGen(FrxRunner().visibleCommands)),
      );
    });

    test('the router is parsed once', () {
      expect(
        ix.parsesOf(
          File(p.join(fx.root.path, 'app/lib/navigation/app_router.dart')),
        ),
        1,
      );
    });

    test('no file is parsed twice', () {
      final twice = [
        for (final pkg in const ['app', 'business', 'ui'])
          for (final f in ix.filesUnder(
            Directory(p.join(fx.root.path, pkg, 'lib')),
          ))
            if (ix.parsesOf(f) > 1) r'${p.basename(f.path)} ×${ix.parsesOf(f)}',
      ];
      expect(twice, isEmpty);
    });

    test('each package lib is walked once', () {
      // Per directory, on the index the audit actually ran against. Counting a
      // *second* audit's extra walks would only prove the cache works — a first
      // audit that swept app/lib twice under two different listing keys would
      // sail straight through that, and did.
      for (final pkg in const ['app', 'business', 'ui']) {
        expect(
          ix.walksOf(Directory(p.join(fx.root.path, pkg, 'lib'))),
          1,
          reason: '$pkg/lib',
        );
      }
    });

    test('the pre-filter keeps most of the tree unparsed', () {
      // The placement rules look at every file in three packages and parse the
      // handful that could match. If that stopped being true the audit would
      // still be correct and would have stopped being affordable — so the bar
      // is "most", not "at least one".
      //
      // The wiring files are not part of that bargain and never were. The audit
      // reaches them *by name* — `AppState`, the router, the store's change
      // log, the selectors facade — because a check about the facade has one
      // file to read and knows which. Counting them here would make the ratio
      // report on something other than the sweep, and the two move in opposite
      // directions: adding a named-file check is cheap and would look like the
      // sweep getting worse.
      const addressed = {
        'app_state.dart',
        'app_router.dart',
        'store.dart',
        'selectors.dart',
        // The state files `AppState` composes: compared with the facade.
        'connectivity_state.dart',
        'log_in_state.dart',
      };
      final all = [
        for (final pkg in const ['app', 'business', 'ui'])
          for (final f in ix.filesUnder(
            Directory(p.join(fx.root.path, pkg, 'lib')),
          ))
            if (!addressed.contains(p.basename(f.path))) f,
      ];
      final parsed = all.where((f) => ix.parsesOf(f) > 0).length;
      expect(all, isNotEmpty);
      expect(
        parsed * 2,
        lessThan(all.length),
        reason: '$parsed of ${all.length} parsed',
      );
    });
  });

  test('a path in a finding is named from the project root, wherever frx '
      'ran', () async {
    // In process the cwd is tools/ and the fixture a temp dir elsewhere: this
    // is `doctor --root` from another directory. Named from the cwd, a path
    // would read `../../tmp/…` here and `business/lib/…` from the root, and
    // the editor, which runs from the root, would see neither.
    const facade = 'business/lib/redux/selectors.dart';
    final twice = fx
        .read(facade)
        .replaceFirst(
          'String? get email => _state.logIn.email;',
          'String? get email => _state.logIn.email;\n'
              '  String? get address => _state.logIn.email;',
        );
    fx.file('app/lib/connectors/home_page_connector.dart').deleteSync();
    fx
      ..put('.claude/settings.json', '{ not json\n')
      // Selected by the placement sweep's pre-filter, so the audit parses it.
      ..put('ui/lib/stray.dart', 'extension type SelectStray(AppState _s) {\n')
      ..put(facade, twice);

    final messages = [for (final f in await findings()) '${f['message']}'];

    String rel(String posix) => p.joinAll(posix.split('/'));
    final connector = rel('app/lib/connectors/home_page_connector.dart');
    final state = rel('business/lib/redux/log_in/models/log_in_state.dart');
    for (final expected in [
      'Route HomeRoute has no $connector.',
      '${rel('.claude/settings.json')} is not valid JSON',
      '${rel('ui/lib/stray.dart')} does not parse',
      '${rel(facade)} — SelectLogIn',
      '$state — freezed part missing',
    ]) {
      expect(messages, contains(startsWith(expected)), reason: '$messages');
    }
    // Not `contains('../')`: a dangling import's message quotes the import.
    for (final message in messages) {
      expect(message, isNot(startsWith('..')));
      expect(message, isNot(contains(fx.root.path)));
    }
  });
}
