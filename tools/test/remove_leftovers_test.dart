import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/commands/remove/leftovers.dart';
import 'package:tools/src/commands/remove/removal.dart';
import 'package:tools/src/engine/changeset.dart';
import 'package:tools/src/engine/write_path.dart';
import 'package:tools/src/model/substate_artifact.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// What every kind of `remove` says about the code it leaves naming what it
/// takes away.
///
/// Each removal used to answer that for itself or not at all, and most said
/// nothing: the preview listed the files to delete, the closing line said "run
/// `frx doctor`", and the persistor importing a deleted state, the connector
/// dispatching a deleted action, the home page pushing a deleted route were
/// found by the analyzer afterwards. The previews here are only previews —
/// what is asserted is that the plan names them before anything is done.
///
/// Some cases scaffold what they remove with `add-action`; the fixture's
/// `dart format` is off, since what is asserted is the preview, not a layout.
void main() {
  final fx = useFixture(format: false, bareStates: true);

  Future<String> preview(List<String> args) async {
    final res = await runInProcess(fx, ['remove', ...args]);
    expect(res.exitCode, 0, reason: res.stderr);
    // A plan names files the platform's way; the cases here name them one way.
    return res.stdout.replaceAll(p.separator, '/');
  }

  Matcher leaves(String file, String names) =>
      contains('$file still names $names');

  test('a substate: its importers, and the readers of its slot', () async {
    fx
      ..put(
        'business/lib/persistor.dart',
        "import 'redux/log_in/models/log_in_state.dart';\n"
            'final s = LogInState();\n',
      )
      // Imports nothing of the substate; reads it through the facade.
      ..put(
        'app/lib/app.dart',
        'class F with Selectors { String? get e => logIn.email; }\n',
      )
      // A local of the same name is not the slot.
      ..put('ui/lib/x.dart', 'void f() { final logIn = 1; print(logIn); }\n');

    final out = await preview(['log_in', '--kind', 'substate']);
    expect(out, leaves('business/lib/persistor.dart', 'log_in_state.dart'));
    expect(out, contains('app/lib/app.dart still names .logIn'));
    expect(out, isNot(contains('ui/lib/x.dart')));
  });

  test('a page: the hop add-nav wrote to it', () async {
    // `onTapTasks` dispatching `GoAction.push(TasksRoute())` — the route is
    // generated from the connector being deleted.
    fx.put(
      'app/lib/connectors/log_in_page_connector.dart',
      '@RoutePage()\nclass LogInPageConnector {\n'
          '  void onTapHome() => push(const HomeRoute());\n}\n',
    );
    final out = await preview(['home', '--kind', 'page']);
    expect(
      out,
      leaves('app/lib/connectors/log_in_page_connector.dart', 'HomeRoute'),
    );
  });

  test('a model: the state field typed with it', () async {
    fx
      ..put('models/lib/task.dart', 'class Task {}\n')
      ..put(
        'business/lib/redux/log_in/models/extra.dart',
        "import 'package:models/task.dart';\nTask? current;\n",
      );
    final out = await preview(['task', '--kind', 'model']);
    expect(
      out,
      leaves('business/lib/redux/log_in/models/extra.dart', 'task.dart, Task'),
    );
  });

  test('a file nothing names says nothing extra', () async {
    fx.put('models/lib/task.dart', 'class Task {}\n');
    final out = await preview(['task', '--kind', 'model']);
    expect(out, isNot(contains('still names')));
  });

  group('a waiting action and the getter it takes from the facade', () {
    setUp(() async {
      final res = await runInProcess(fx, [
        'add-action',
        'SaveProfile',
        '--state',
        'log_in',
        '-k',
        'waiting',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
    });

    test('a connector that dispatches it and reads the getter is one line, '
        'naming both', () async {
      const connector = 'app/lib/connectors/profile_connector.dart';
      fx.put(
        connector,
        'import '
        "'package:business/redux/log_in/actions/save_profile_action.dart';\n"
        'class P with Selectors {\n'
        '  bool get busy => logIn.isWaiting;\n'
        '  void save() => dispatch(SaveProfileAction());\n'
        '}\n',
      );

      final out = await preview(['SaveProfile']);
      expect(
        out,
        leaves(
          connector,
          'save_profile_action.dart, SaveProfileAction, .isWaiting',
        ),
      );
      expect(connector.allMatches(out), hasLength(1), reason: out);
    });

    test(
      'a longer name that starts with the getter is not a read of it',
      () async {
        // `isWaitingForType` is async_redux's own, and the connector below
        // reads nothing the removal takes.
        fx.put(
          'app/lib/connectors/busy_connector.dart',
          'bool busy(Wait w) => w.isWaitingForType<Object>();\n',
        );

        final out = await preview(['SaveProfile']);
        expect(out, isNot(contains('busy_connector.dart')));
      },
    );
  });

  test('a field: whatever still copies it into the slice, or reads it '
      'through the slot', () async {
    fx
      // The fixture's `value` has no setter, so the deletion list is empty
      // and what is named here is only what reads the field.
      ..put(
        'business/lib/redux/connectivity/actions/reset_action.dart',
        'AppState reduce() => state.copyWith.logIn(value: null);\n',
      )
      ..put(
        'app/lib/connectors/value_connector.dart',
        'class C with Selectors { String? get v => logIn.value; }\n',
      )
      // A `value` that is somebody else's: a widget parameter and a notifier.
      ..put(
        'ui/lib/switch.dart',
        'Object s(ValueNotifier<bool> n) => Switch(value: n.value);\n',
      );

    final out = await preview([
      'value',
      '--kind',
      'field',
      '--state',
      'log_in',
    ]);
    expect(
      out,
      leaves(
        'business/lib/redux/connectivity/actions/reset_action.dart',
        '.value',
      ),
    );
    expect(
      out,
      contains('app/lib/connectors/value_connector.dart still names .value'),
    );
    expect(out, isNot(contains('ui/lib/switch.dart')));
  });

  group('what a member removal names, and what it does not', () {
    test('a read through a facade built on the spot', () async {
      // `SelectSession(state).isAvailable` in the template's `run_env.dart`:
      // the token before the member is `)`, and only a slot counted.
      fx
        ..put(
          'app/lib/run_env.dart',
          'bool known(AppState state) => SelectLogIn(state).email != null;\n',
        )
        ..put(
          'business/test/log_in_test.dart',
          'void main() => print(SelectLogIn(store.state)?.email);\n',
        );
      final out = await preview(['SelectLogIn.email', '--kind', 'selector']);
      expect(out, contains('app/lib/run_env.dart still names .email'));
      expect(
        out,
        contains('business/test/log_in_test.dart still names .email'),
      );
    });

    test('a selector leaves the writes of the state field alone', () async {
      // The getter goes; the field `copyWith.logIn(email:)` writes does not.
      fx.put(
        'business/lib/redux/log_in/actions/set_email_action.dart',
        "AppState reduce() => state.copyWith.logIn(email: 'a');\n",
      );
      final out = await preview(['SelectLogIn.email', '--kind', 'selector']);
      expect(out, isNot(contains('set_email_action.dart')));
    });

    test('a call merely named like the slot is not a copy of it', () async {
      fx.put(
        'app/lib/connectors/sign_in.dart',
        'void go(Api authApi) => authApi.logIn(value: 1);\n',
      );
      final out = await preview([
        'value',
        '--kind',
        'field',
        '--state',
        'log_in',
      ]);
      expect(out, isNot(contains('sign_in.dart')));
    });

    test('a reducer reaching the slice through a local', () async {
      fx.put(
        'business/lib/redux/log_in/actions/normalize_action.dart',
        'AppState reduce() {\n'
            '  final s = state.logIn;\n'
            '  return state.copyWith(logIn: s.copyWith(value: s.value));\n'
            '}\n',
      );
      final out = await preview([
        'value',
        '--kind',
        'field',
        '--state',
        'log_in',
      ]);
      expect(
        out,
        leaves(
          'business/lib/redux/log_in/actions/normalize_action.dart',
          '.value',
        ),
      );
    });

    test('a field named with a pseudo-keyword', () async {
      final add = await runInProcess(fx, [
        'add-field',
        'log_in',
        'source:String?',
      ]);
      expect(add.exitCode, 0, reason: add.stderr);
      fx.put(
        'app/lib/connectors/source_connector.dart',
        'class C with Selectors { String? get s => logIn.source; }\n',
      );
      final out = await preview([
        'source',
        '--kind',
        'field',
        '--state',
        'log_in',
      ]);
      expect(out, contains('source_connector.dart still names .source'));
    });

    test('an accessor the getter takes with it', () async {
      final add = await runInProcess(fx, [
        'add-substate',
        'tasks',
        '-k',
        'table',
      ]);
      expect(add.exitCode, 0, reason: add.stderr);
      expect(
        fx.read('business/lib/redux/selectors.dart'),
        contains('byId('),
        reason: 'the table kind derives an accessor from its getter',
      );
      fx.put(
        'app/lib/connectors/task_connector.dart',
        'class C with Selectors { Object t(int id) => tasks.byId(id); }\n',
      );
      final out = await preview([
        'table',
        '--kind',
        'field',
        '--state',
        'tasks',
      ]);
      expect(out, contains('task_connector.dart still names .byId'));
    });

    test('an owner whose name has a one-letter word', () async {
      // Read back from `SelectQAndA`, the owner was a slot called `qandA`.
      for (final args in [
        ['add-substate', 'q_and_a'],
        ['add-action', 'Load', '--state', 'q_and_a', '-k', 'waiting'],
      ]) {
        final r = await runInProcess(fx, args);
        expect(r.exitCode, 0, reason: r.stderr);
      }
      fx.put(
        'app/lib/connectors/quiz_connector.dart',
        'class C with Selectors { bool get busy => qAndA.isWaiting; }\n',
      );
      final out = await preview([
        'SelectQAndA.isWaiting',
        '--kind',
        'selector',
      ]);
      expect(out, contains('quiz_connector.dart still names .isWaiting'));
    });
  });

  test('a class of the same name imported from elsewhere is not the one '
      'removed', () async {
    // `SetEmailAction` in two slices. The log-in connector imports its own,
    // and was listed as "will not compile" when the other slice went.
    for (final s in const ['log_in', 'connectivity']) {
      fx.put(
        'business/lib/redux/$s/actions/set_email_action.dart',
        'class SetEmailAction {}\n',
      );
    }
    fx
      ..put(
        'app/lib/connectors/email_connector.dart',
        "import 'package:business/redux/log_in/actions/set_email_action.dart';"
            '\nfinal a = SetEmailAction();\n',
      )
      ..put(
        'app/lib/connectors/other_connector.dart',
        'final a = SetEmailAction();\n',
      );
    final out = await preview(['connectivity', '--kind', 'substate']);
    expect(out, isNot(contains('email_connector.dart')));
    expect(
      out,
      contains('other_connector.dart still names SetEmailAction'),
      reason: 'a name nothing else in reach declares is still the removed one',
    );
  });

  test('the sweep is a warning of the plan, and parses what it must', () {
    // In the plan's warnings, so the --json preview the editor shows carries
    // it; and a candidate is parsed only when it names the owning slice too.
    fx
      ..put(
        'app/lib/connectors/value_connector.dart',
        'class C with Selectors { String? get v => logIn.value; }\n',
      )
      ..put(
        'ui/lib/switch.dart',
        'Object s(ValueNotifier<bool> n) => Switch(value: n.value);\n',
      );
    final repo = FrxWorkspace(fx.root);
    final ix = SourceIndex();
    late WritePlan plan;
    withSourceIndex(ix, () {
      plan = withLeftovers(
        Removal(
          WritePlan(changes: Changeset([]), header: 'Remove field "value"'),
          members: [
            RemovedMember.field(SubstateArtifact.parse('log_in'), 'value'),
          ],
        ),
        repo,
      );
    });
    expect(
      plan.warnings,
      contains(contains('value_connector.dart still names .value')),
    );
    expect(
      ix.parsesOf(fx.file('app/lib/connectors/value_connector.dart')),
      1,
    );
    expect(
      ix.parsesOf(fx.file('ui/lib/switch.dart')),
      0,
      reason: 'it says `value`, and nothing of the slice that owns it',
    );
  });

  test(
    'a selector: the connectors reading it, not the words it starts',
    () async {
      fx
        ..put(
          'app/lib/connectors/email_connector.dart',
          'class C with Selectors { String? get e => logIn.email; }\n',
        )
        ..put(
          'ui/lib/email_field.dart',
          'bool ok(String s) => s.emailIsValid;\n',
        );

      final out = await preview(['SelectLogIn.email', '--kind', 'selector']);
      expect(out, leaves('app/lib/connectors/email_connector.dart', '.email'));
      expect(out, isNot(contains('ui/lib/email_field.dart')));
    },
  );
}
