import 'package:test/test.dart';
import 'package:tools/src/engine/format_edited.dart';
import 'package:tools/src/util/doc_comment.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/parses.dart';

/// What a command does to the lines around the ones it writes: nothing.
///
/// Counted in a real project before this held: of fifty-eight hand edits to its
/// facade nine only took out blank lines `remove` had left, and two new fields
/// changed seven more lines than they added. `--no-format` was the way out of
/// the second, and put three fields on one line instead.
void main() {
  const statePath = 'business/lib/redux/log_in/models/log_in_state.dart';
  const facadePath = 'business/lib/redux/selectors.dart';

  /// The lines of [before] that [after] no longer has.
  List<String> lost(String before, String after) {
    final left = after.split('\n');
    return [
      for (final line in before.split('\n'))
        if (!left.remove(line)) line,
    ];
  }

  group('with --no-format', () {
    final fx = useFixture(format: false);

    Future<void> ok(List<String> args) async {
      final res = await runInProcess(fx, args);
      expect(res.exitCode, 0, reason: '$args\n${res.stderr}');
    }

    test('three fields come out as three lines, three getters apart', () async {
      fx.put(statePath, r'''
import 'package:freezed_annotation/freezed_annotation.dart';

part 'log_in_state.freezed.dart';

@freezed
abstract class LogInState with _$LogInState {
  const factory LogInState({
    String? email,
    String? password,
  }) = _LogInState;
}
''');
      final facade = fx.read(facadePath);
      await ok(['add-field', 'log_in', 'nickname:String?']);
      await ok(['add-field', 'log_in', 'attempts:int', '-d', '0']);
      await ok(['add-field', 'log_in', 'lockedAt:DateTime?', '--doc', 'Till.']);

      expect(
        fx.read(statePath),
        contains('''
    String? email,
    String? password,
    String? nickname,
    @Default(0) int attempts,
    /// Till.
    DateTime? lockedAt,
  }) = _LogInState;
'''),
      );
      expect(lost(facade, fx.read(facadePath)), isEmpty);
      expect(
        fx.read(facadePath),
        contains('''
  int get attempts => _state.logIn.attempts;

  /// Till.
  DateTime? get lockedAt => _state.logIn.lockedAt;
}
'''),
      );
    });

    test('a field added and removed leaves the facade as it was', () async {
      fx.put(
        facadePath,
        fx
            .read(facadePath)
            .replaceFirst(
              '  String? get email => _state.logIn.email;\n',
              '  String? get email => _state.logIn.email;\n\n'
                  '  bool get isKnown => email != null;\n',
            ),
      );
      final state = fx.read(statePath);
      final facade = fx.read(facadePath);
      await ok(['add-field', 'log_in', 'nickname:String?', '--doc', 'Shown.']);
      expect(fx.read(facadePath), isNot(facade));
      await ok([
        'remove',
        'nickname',
        '--kind',
        'field',
        '--state',
        'log_in',
        '--apply',
      ]);
      expect(fx.read(facadePath), facade);

      // The state's one line was opened up for the comment, and is not folded
      // back; the declaration is the one it had.
      String code(String s) => s.replaceAll(RegExp(r'[\s,]'), '');
      expect(code(fx.read(statePath)), code(state));
      expectParses(fx.read(statePath));
    });
  });

  group('--doc', () {
    final fx = useFixture(format: false);

    Future<Ran> run(List<String> args) => runInProcess(fx, args);

    test('goes above the field and above its getter', () async {
      final res = await run([
        'add-field',
        'log_in',
        'attempts:int',
        '-d',
        '0',
        '--doc',
        'Failed attempts since the last success.',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      const doc = '/// Failed attempts since the last success.';
      expect(
        fx.read(statePath),
        contains('    $doc\n    @Default(0) int attempts,\n'),
      );
      expect(
        fx.read(facadePath),
        contains('  $doc\n  int get attempts => _state.logIn.attempts;\n'),
      );
      expectParses(fx.read(statePath));
    });

    test('and above a computed getter', () async {
      final res = await run([
        'add-selector',
        'log_in',
        'isKnown',
        '-t',
        'bool',
        '-e',
        'email != null',
        '--doc',
        'Whether there is an address to write to.',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(
        fx.read(facadePath),
        contains(
          '\n\n  /// Whether there is an address to write to.\n'
          '  bool get isKnown => email != null;\n',
        ),
      );
    });

    test('without it there is no comment', () async {
      await run(['add-field', 'log_in', 'nickname:String?']);
      await run(['add-selector', 'log_in', 'other']);
      expect(fx.read(statePath), isNot(contains('///')));
      expect(fx.read(facadePath), isNot(contains('Returns')));
    });

    test('a blank one is a usage error', () async {
      final res = await run(['add-field', 'log_in', 'a:int?', '--doc', ' ']);
      expect(res.exitCode, 64);
      expect(res.stderr, contains('--doc is empty'));
    });

    test('a retype keeps the comment there, and --doc replaces it', () async {
      await run(['add-field', 'log_in', 'seen:int?', '--doc', 'Unread count.']);
      var res = await run(['add-field', 'log_in', 'seen:String?', '--force']);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(
        fx.read(statePath),
        contains('/// Unread count.\n    String? seen'),
      );
      expect(fx.read(facadePath), contains('/// Unread count.\n  String? get'));

      // The type is the same this time; the comment alone is new.
      res = await run([
        'add-field',
        'log_in',
        'seen:String?',
        '--force',
        '--doc',
        'Id of the last one read.',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      for (final path in [statePath, facadePath]) {
        expect(fx.read(path), contains('/// Id of the last one read.\n'));
        expect(fx.read(path), isNot(contains('Unread')));
        expectParses(fx.read(path));
      }
    });

    test('is wrapped, and keeps the lines it came in', () {
      expect(docComment(null), '');
      expect(docComment('One.\n\n/// Two.\n'), '/// One.\n///\n/// Two.\n');
      final long = docComment('word ' * 40);
      expect(long.trim().split('\n'), hasLength(3));
      expect(
        long.split('\n').every((line) => line.length + 4 <= 80),
        isTrue,
      );
    });
  });

  group('formatting', () {
    final fx = useFixture();

    test('leaves the lines of others as they were', () async {
      // Lined up by hand, and a signature the formatter would split.
      fx.put(
        facadePath,
        fx
            .read(facadePath)
            .replaceFirst(
              '  String? get email => _state.logIn.email;\n',
              '  String?  get email    => _state.logIn.email;\n'
                  '  bool     get isKnown  => email != null;\n\n'
                  '  bool matches(String? address, {required bool exact, '
                  'String? orElse}) => address == email && exact;\n',
            ),
      );
      final before = fx.read(facadePath);
      expect(before, contains('orElse'));
      final res = await runInProcess(fx, [
        'add-field',
        'log_in',
        'nickname:String?',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      final after = fx.read(facadePath);
      expect(lost(before, after), isEmpty);
      expect(
        after,
        contains('  String? get nickname => _state.logIn.nickname;'),
      );
    });

    test('still lays out what the command wrote', () async {
      const greeting =
          "email == null ? 'Hello, whoever you turn out to be' "
          ": 'Hello again, and welcome back'";
      final res = await runInProcess(fx, [
        'add-selector',
        'log_in',
        'greeting',
        '-t',
        'String',
        '-e',
        greeting,
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(fx.read(facadePath), contains('get greeting'));
      expect(
        fx.read(facadePath).split('\n').every((line) => line.length <= 80),
        isTrue,
      );
    });
  });

  group('formattedWhereEdited', () {
    test('a file that was formatted comes out formatted', () {
      expect(
        formattedWhereEdited(
          before: 'a\n',
          formattedBefore: 'a\n',
          edited: 'a\nb  c\n',
          formatted: 'a\nb c\n',
        ),
        'a\nb c\n',
      );
    });

    test('a change the formatter wanted already is not made', () {
      expect(
        formattedWhereEdited(
          before: 'x  y\nmiddle\n',
          formattedBefore: 'x y\nmiddle\n',
          edited: 'x  y\nmiddle\nb  c\n',
          formatted: 'x y\nmiddle\nb c\n',
        ),
        'x  y\nmiddle\nb c\n',
      );
    });

    test('a blank line is told from another by what is above it', () {
      // The formatter wanted one under `b` before; the one under `c` is ours.
      expect(
        formattedWhereEdited(
          before: 'a\nb\nd\n',
          formattedBefore: 'a\nb\n\nd\n',
          edited: 'a\nb\nd\nc\ne\n',
          formatted: 'a\nb\n\nd\nc\n\ne\n',
        ),
        'a\nb\nd\nc\n\ne\n',
      );
    });

    test('never half of an expression', () {
      // `),` recurs, and pairs up with the wrong one: taken apart, one change
      // would hold the `g(` whose `)` is in the next.
      const edited = 'f(a,\n),\ng(b, c),\nh\n';
      const formatted = 'f(a),\ng(\nb,\nc,\n),\nh\n';
      final out = formattedWhereEdited(
        before: 'z  z\nmiddle\nh\n',
        formattedBefore: 'z z\nmiddle\nh\n',
        edited: 'z  z\nmiddle\n$edited',
        formatted: 'z z\nmiddle\n$formatted',
      );
      expect(out, 'z  z\nmiddle\n$formatted');
    });
  });
}
