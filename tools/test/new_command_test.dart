import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `frx new` — the wizard turns answers into the argv of a real command, echoes
/// that line, and runs it.
///
/// It was the one command with no test of its own, because it read
/// `stdin.readLineSync()` directly and every in-process seam went around it.
/// The answers now arrive through the console, so a test is a string.
///
/// The menu is numbered in the order the wizard lists it: 1 substate, 2 page,
/// 3 action, 4 tabs, 5 model, 6 enum, 7 widget, 8 connector, 9 service,
/// 10 retrofit, 11 theme-extension.
void main() {
  final fx = useFixture();

  test('substate: a kind other than the default becomes -k', () async {
    final r = await runInProcess(
      fx,
      ['new'],
      input: '1\nuser profile\n2\nn\n',
    );

    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('> frx add-substate user profile -k search'));
    final stateFile = fx.file(
      'business/lib/redux/user_profile/models/user_profile_state.dart',
    );
    expect(
      stateFile.existsSync(),
      isTrue,
      reason: 'the echoed command line is the one that ran',
    );
  });

  test(
    'substate: the default kind is left to .frxrc, and offered first',
    () async {
      // Passing `-k value` for an accepted default overrode the project's own
      // `substateKind`, which the runner applies only to a flag left unset.
      fx.put('.frxrc', '{"substateKind": "table", "format": false}');
      final r = await runInProcess(fx, ['new'], input: '1\ncart\n\nn\n');

      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      expect(r.stdout, contains('  1. table'));
      expect(r.stdout, contains('> frx add-substate cart --root'));
      expect(
        fx.read('business/lib/redux/cart/models/cart_state.dart'),
        contains('IMap<int, Object> table'),
      );
    },
  );

  test('page: a yes to public becomes --public', () async {
    final r = await runInProcess(fx, ['new'], input: '2\nsettings\ny\nn\n');

    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('> frx add-page settings --public'));
    expect(
      fx.read('app/lib/navigation/app_router.dart'),
      contains('SettingsRoute'),
    );
  });

  test('enum: a comma list becomes one -v per value', () async {
    final r = await runInProcess(
      fx,
      ['new'],
      input: '6\npriority\nlow, high\n',
    );

    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('> frx add-enum priority -v low -v high'));
  });

  test('the option name is accepted in place of its number', () async {
    final r = await runInProcess(fx, ['new'], input: 'enum\npriority\nlow\n');

    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('> frx add-enum priority -v low'));
  });

  test('a name that is not a name is asked again, not passed on', () async {
    final r = await runInProcess(
      fx,
      ['new'],
      input: '6\n1abc\npriority\nlow\n',
    );

    expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
    expect(r.stdout, contains('(invalid'));
    expect(r.stdout, contains('> frx add-enum priority -v low'));
  });

  test(
    'the end of input aborts with the usage code and runs nothing',
    () async {
      final r = await runInProcess(fx, ['new'], input: '1\n');

      expect(r.exitCode, 64);
      expect(r.stdout, contains('Aborted.'));
      expect(r.stdout, isNot(contains('> frx')));
    },
  );

  group('every entry builds a line its command accepts', () {
    // The wizard spells each target's flags, and a spelling can outlive the
    // flag: `add-model --json` became machine output, and `add-widget` came to
    // require a `--dir` the wizard never asked for. So each entry is run, and
    // its echoed line parsed by the command it names.
    setUp(() => fx.file('.frxrc').writeAsStringSync('{"format": false}'));

    const entries = <(String, String, String)>[
      ('substate', '1\ncart\n1\nn\n', 'add-substate cart'),
      ('page', '2\nsettings\nn\nn\n', 'add-page settings'),
      (
        'action',
        '3\nping\nlog_in\n2\n\n',
        'add-action ping -s log_in -k async',
      ),
      (
        'tabs',
        '4\nshell\nfeed, profile\nn\n',
        'add-tabs shell -t feed -t profile',
      ),
      ('model', '5\nuser\n\ny\nn\n', 'add-model user --serializable'),
      ('enum', '6\npriority\nlow\n', 'add-enum priority -v low'),
      (
        'widget',
        '7\navatar\n1\ncards\n',
        'add-widget avatar --dir cards',
      ),
      ('connector', '8\navatar\n', 'add-connector avatar'),
      ('service', '9\nclock\n', 'add-service clock'),
      ('retrofit', '10\ncatalog\nn\n', 'add-retrofit catalog'),
      ('theme-extension', '11\nspacing\nn\n', 'add-theme-extension spacing'),
    ];

    // A connector builds a widget that exists, so that entry has one to find.
    const before = <String, List<String>>{
      'connector': ['add-widget', 'avatar', '-k', 'view', '--dir', 'cards'],
    };

    for (final (entry, input, line) in entries) {
      test(entry, () async {
        if (before[entry] case final seed?) {
          final seeded = await runInProcess(fx, seed);
          expect(
            seeded.exitCode,
            0,
            reason: '${seeded.stdout}\n${seeded.stderr}',
          );
        }
        final r = await runInProcess(fx, ['new'], input: input);

        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        expect(r.stdout, contains('> frx $line --root'));
        final [command, ...rest] = line.split(' ');
        expect(
          () => FrxRunner().commands[command]!.argParser.parse(rest),
          returnsNormally,
        );
      });
    }

    test('a yes to fromJson/toJson is a serializable model', () async {
      // `--json` parses too — as machine output — so the line alone would not
      // tell the two apart; the model does.
      final r = await runInProcess(fx, ['new'], input: '5\nuser\n\ny\nn\n');

      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      expect(fx.read('models/lib/user.dart'), contains('fromJson'));
    });

    test('a widget kind offers the folder it usually lives in', () async {
      // 2 is `field` — the default, `view`, is listed first — and an empty
      // answer takes the folder a field lives in.
      final r = await runInProcess(fx, ['new'], input: '7\npin\n2\n\n');

      expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
      expect(r.stdout, contains('> frx add-widget pin -k field --dir inputs'));
    });

    test(
      'a widget folder that is neither in use nor a name is asked again',
      () async {
        final r = await runInProcess(
          fx,
          ['new'],
          input: '7\navatar\n1\nMy Cards\ncards\n',
        );

        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        expect(r.stdout, contains('(invalid'));
        expect(r.stdout, contains('--dir cards'));
      },
    );

    test(
      'a folder add-widget refuses is asked again, with its reason',
      () async {
        // `pages`, `theme` and `abc_` matched the wizard's own pattern, so the
        // interview finished and the command it built exited 64.
        final r = await runInProcess(
          fx,
          ['new'],
          input: '7\navatar\n1\npages\ntheme\nabc_\ncards\n',
        );

        expect(r.exitCode, 0, reason: '${r.stdout}\n${r.stderr}');
        expect(r.stdout, contains('add-page'));
        expect(r.stdout, contains('did you mean "abc"'));
        expect(r.stdout, contains('> frx add-widget avatar --dir cards'));
      },
    );
  });

  test('--root travels to the command it builds', () async {
    // `runInProcess` appends `--root <fixture>`; the wizard has to hand it on,
    // or the command it runs resolves from the cwd instead.
    final r = await runInProcess(fx, ['new'], input: '6\npriority\nlow\n');

    expect(r.stdout, contains('--root ${fx.root.path}'));
  });
}
