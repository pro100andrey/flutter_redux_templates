import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// The one package whose import line is longer than a source line:
/// its name is both the package and the file.
const _fic = 'fast_immutable_collections';

/// `frx add-selector` adds a getter to a substate's `Select<Pascal>` block.
///
/// Every assertion reads the text the splice wrote, so the fixture turns
/// `dart format` off.
void main() {
  final fx = useFixture(format: false);

  String selectors() => fx.read('business/lib/redux/selectors.dart');

  test(
    'adds a getter reading the state field of the same name by default',
    () async {
      // `value`, not `email`: the fixture's facade already carries a
      // hand-written `get email`, so asking for that one takes the
      // already-present branch and the command writes nothing — this assertion
      // used to pass against text the fixture shipped rather than anything the
      // command did.
      final res = await runInProcess(fx, [
        'add-selector',
        'log_in',
        'value',
        '--type',
        'String?',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(selectors(), contains('String? get value => _state.logIn.value;'));
      // Carrying the `///` its neighbours all carry — the four hand-written in
      // the template and every one `add-substate` scaffolds. A bare getter was
      // this command disagreeing with the file it writes into.
      expect(
        selectors(),
        contains(
          '  /// Returns value\n'
          '  String? get value => _state.logIn.value;',
        ),
      );
    },
  );

  test('--type pulls in the package that supplies it', () async {
    // selectors.dart need not already import what an arbitrary --type names.
    final res = await runInProcess(fx, [
      'add-selector',
      'log_in',
      'tags',
      '--type',
      'IList<String>',
      '--expr',
      '_state.logIn.tags',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(
      selectors(),
      contains(
        "import 'package:$_fic/$_fic.dart';",
      ),
    );
  });

  test('--type pulls in the project model that supplies it', () async {
    // What add-field asks too: a type this repository declares has no entry
    // in the package table, so selectors.dart got `Task?` and no import.
    fx.put('models/lib/task.dart', 'class Task {}\n');
    final res = await runInProcess(fx, [
      'add-selector',
      'log_in',
      'pinned',
      '--type',
      'Task?',
      '--expr',
      'null',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(selectors(), contains("import 'package:models/task.dart';"));
  });

  test('honours a custom --expr', () async {
    final res = await runInProcess(fx, [
      'add-selector',
      'log_in',
      'isSignedIn',
      '--type',
      'bool',
      '--expr',
      '_state.logIn.value != null',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(
      selectors(),
      contains('bool get isSignedIn => _state.logIn.value != null;'),
    );
  });

  // `nickname` below, not `email`, for the reason the first test gives: the
  // fixture already carries `get email`, so both of these used to pass
  // against the fixture's own text with the command writing nothing.

  test('lands inside the right SelectLogIn block', () async {
    final res = await runInProcess(fx, [
      'add-selector',
      'log_in',
      'nickname',
      '--type',
      'String?',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    final src = selectors();
    // The getter sits between a block's opening and its closing brace.
    String block(String type) {
      final start = src.indexOf('extension type $type');
      return src.substring(start, src.indexOf('}', start));
    }

    expect(block('SelectLogIn'), contains('get nickname'));
    // The other selector type is untouched.
    expect(block('SelectConnectivity'), isNot(contains('nickname')));
  });

  test('adding the same selector twice is idempotent', () async {
    await runInProcess(fx, [
      'add-selector',
      'log_in',
      'nickname',
      '--type',
      'String?',
    ]);
    final before = selectors();
    expect(before, contains('get nickname'), reason: 'the first one wrote');
    final res = await runInProcess(fx, [
      'add-selector',
      'log_in',
      'nickname',
      '--type',
      'String?',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('already present'));
    expect(selectors(), before);
  });

  test('an unwired substate is a clean error', () async {
    final res = await runInProcess(fx, ['add-selector', 'nope', 'x']);
    expect(res.exitCode, 70);
    expect(res.stderr, contains('SelectNope'));
  });
}
