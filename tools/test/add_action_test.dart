import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `add-action --state` names a substate the way `add-field`'s first argument
/// does, and is held to the same test: the slice has a state file.
void main() {
  late Fixture fx;
  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  test('a folder under redux that is not a substate is refused', () async {
    // `common`, `models` and `services` sit beside the substates, and only the
    // folder's existence was asked: `-s common` wrote a reducer into the shared
    // `redux/common/actions/` that no slice owns.
    for (final shared in ['common', 'services']) {
      fx.file('business/lib/redux/$shared/placeholder.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// shared\n');

      final r = await runInProcess(fx, ['add-action', 'ping', '-s', shared]);
      expect(r.exitCode, 70, reason: shared);
      expect(r.stderr, contains('Substate "$shared" has no'), reason: shared);
      expect(
        fx
            .file('business/lib/redux/$shared/actions/ping_action.dart')
            .existsSync(),
        isFalse,
        reason: shared,
      );
    }
  });

  test('a missing --state is a usage error', () async {
    final r = await runInProcess(fx, ['add-action', 'ping']);
    expect(r.exitCode, 64);
    expect(r.stderr, contains('--state <substate> is required'));
  });

  test('a --state that is not a name says which flag it was', () async {
    final r = await runInProcess(fx, ['add-action', 'ping', '-s', '_bad']);
    expect(r.exitCode, 64);
    expect(r.stderr, contains('Invalid --state "_bad"'));
  });

  test('a substate that is wired takes the action', () async {
    final r = await runInProcess(fx, [
      'add-action',
      'ping',
      '-s',
      'log_in',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(
      fx
          .file('business/lib/redux/log_in/actions/ping_action.dart')
          .existsSync(),
      isTrue,
    );
  });
}
