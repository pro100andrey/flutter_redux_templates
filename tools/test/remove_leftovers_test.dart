import 'package:test/test.dart';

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
  final fx = useFixture(format: false);

  Future<String> preview(List<String> args) async {
    final res = await runInProcess(fx, ['remove', ...args]);
    expect(res.exitCode, 0, reason: res.stderr);
    return res.stdout;
  }

  Matcher leaves(String file, String names) => allOf(
    contains('Still names what is removed'),
    contains('$file — $names'),
  );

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
    expect(out, contains('app/lib/app.dart — .logIn'));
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
    expect(out, isNot(contains('Still names what is removed')));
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
    expect(out, contains('app/lib/connectors/value_connector.dart — .value'));
    expect(out, isNot(contains('ui/lib/switch.dart')));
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
