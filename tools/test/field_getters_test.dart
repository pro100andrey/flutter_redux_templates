import 'dart:convert';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// A field and its getter on the facade are one fact in two files: what
/// `doctor` says when they have come apart, and what `check` says for one file.
void main() {
  final fx = useFixture(format: false);
  const state = 'business/lib/redux/log_in/models/log_in_state.dart';
  const facade = 'business/lib/redux/selectors.dart';

  void edit(String path, String from, String to) {
    expect(fx.read(path), contains(from));
    fx.put(path, fx.read(path).replaceFirst(from, to));
  }

  void addField(String declaration) =>
      edit(state, '{String? value}', '{String? value, $declaration}');

  void addGetter(String getter) => edit(
    facade,
    '  String? get email => _state.logIn.email;\n',
    '  String? get email => _state.logIn.email;\n  $getter\n',
  );

  Future<List<Map<String, Object?>>> findings() async {
    final res = await runInProcess(fx, ['doctor', '--json']);
    final all =
        (jsonDecode(res.stdout) as Map<String, Object?>)['findings']! as List;
    return [
      for (final f in all.cast<Map<String, Object?>>())
        if ('${f['message']}'.contains('getter') ||
            '${f['message']}'.contains('has no such field'))
          f,
    ];
  }

  group('doctor', () {
    test('has nothing to say of a slice that is whole', () async {
      expect(await findings(), isEmpty);
    });

    test('a field no getter reads: a warning, with the command', () async {
      addField('int? attempts');
      final found = await findings();
      expect(found, hasLength(1));
      expect(found.single, containsPair('severity', 'warn'));
      expect(found.single, containsPair('rule', 'field-without-getter'));
      expect('${found.single['file']}', endsWith('log_in_state.dart'));
      expect(found.single['line'], 7);
      expect(
        found.single['message'],
        contains("`frx add-selector log_in attempts --type 'int?'`"),
      );
    });

    test('the command it names closes it', () async {
      addField('int? attempts');
      final res = await runInProcess(fx, [
        ...['add-selector', 'log_in', 'attempts', '--type', 'int?'],
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(await findings(), isEmpty);
    });

    test('.frxrc turns it off', () async {
      addField('int? attempts');
      fx.put('.frxrc', '{"placement": {"field-without-getter": false}}');
      expect(await findings(), isEmpty);
    });

    test('a getter over a field that is gone: an error', () async {
      addGetter('int? get attempts => _state.logIn.attempts;');
      final found = await findings();
      expect(found, hasLength(1));
      expect(found.single, containsPair('severity', 'error'));
      expect(
        found.single['message'],
        allOf(
          contains('SelectLogIn.attempts reads `logIn.attempts`'),
          contains('frx remove SelectLogIn.attempts --kind selector'),
        ),
      );
    });

    test('a member of the state, or an extension on it, is not one', () async {
      addGetter('int get length => _state.logIn.length;');
      fx.put('business/lib/redux/log_in/lengths.dart', '''
extension Lengths on LogInState {
  int get length => 0;
}
''');
      expect(await findings(), isEmpty);
    });

    test('a slice handed to a function is read by what that reads', () async {
      addField('int? attempts, int? unread');
      addGetter('bool get isLocked => locked(_state.logIn);');
      fx.put(
        'business/lib/redux/log_in/locked.dart',
        'bool locked(LogInState s) => (s.attempts ?? 0) > 3;\n',
      );
      final found = await findings();
      expect(found, hasLength(1));
      expect(found.single['message'], contains('LogInState.unread'));
    });

    test('a slice returned whole is readable whole', () async {
      addField('int? attempts');
      addGetter('LogInState get all => _state.logIn;');
      expect(await findings(), isEmpty);
    });

    test('a file that does not parse is left to the analyzer', () async {
      addField('int? attempts,,');
      expect(await findings(), isEmpty);
    });
  });

  group('check', () {
    Future<Ran> check(List<String> files, [List<String> flags = const []]) =>
        runInProcess(fx, [
          'check',
          ...flags,
          for (final file in files) fx.file(file).path,
        ]);

    test('is silent and 0 for a file that is whole', () async {
      final res = await check([state, facade, 'ui/lib/pages/home_page.dart']);
      expect(res.exitCode, 0);
      expect(res.stdout + res.stderr, isEmpty);
    });

    test('says one gap once, from either end', () async {
      addField('int? attempts');
      for (final files in [
        [state],
        [facade],
        [state, facade],
      ]) {
        final res = await check(files);
        expect(res.exitCode, 1);
        expect(res.stdout.trim().split('\n'), hasLength(1));
        expect(res.stdout, contains('LogInState.attempts has no getter'));
      }
    });

    test('of another slice only from the facade', () async {
      addField('int? attempts');
      const other =
          'business/lib/redux/connectivity/models/connectivity_state.dart';
      expect((await check([other])).exitCode, 0);
    });

    test('a state nothing composes', () async {
      const loose = 'business/lib/redux/loose/models/loose_state.dart';
      fx.put(loose, fx.read(state).replaceAll('LogIn', 'Loose'));
      final res = await check([loose]);
      expect(res.exitCode, 1);
      expect(res.stdout, contains('loose'));
    });

    test('codegen that has not run is not its business', () async {
      // The fixture has no generated part at all, and doctor says so.
      expect(
        (await runInProcess(fx, ['doctor'])).stdout,
        contains('run build_runner'),
      );
      expect((await check([state])).exitCode, 0);
    });

    test('--json is doctor’s shape', () async {
      addField('int? attempts');
      final res = await check([state], ['--json']);
      expect(res.exitCode, 1);
      final found =
          (jsonDecode(res.stdout) as Map<String, Object?>)['findings']! as List;
      expect(
        found.single,
        allOf(
          containsPair('rule', 'field-without-getter'),
          containsPair('severity', 'warn'),
        ),
      );
    });

    test('with no file is a usage error', () async {
      expect((await check([])).exitCode, 64);
    });
  });

  test('doctor reports a stale reducer, and .frxrc silences it', () async {
    fx.put('business/lib/redux/log_in/actions/load_action.dart', '''
class LoadAction extends Action {
  @override
  Future<AppState?> reduce() async => state.copyWith.logIn(value: 'a');
}
''');
    Future<Iterable<Map<String, Object?>>> stale() async {
      final res = await runInProcess(fx, ['doctor', '--json']);
      return ((jsonDecode(res.stdout) as Map<String, Object?>)['findings']!
              as List)
          .cast<Map<String, Object?>>()
          .where((f) => f['rule'] == 'stale-reducer-state');
    }

    final found = await stale();
    expect(found, hasLength(1));
    expect(found.single['message'], contains('LoadAction.reduce()'));
    expect(found.single['line'], 3);
    fx.put('.frxrc', '{"placement": {"stale-reducer-state": false}}');
    expect(await stale(), isEmpty);
  });
}
