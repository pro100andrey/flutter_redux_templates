import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/parses.dart';

/// `add-field --force` on a field that already exists: rewrite its declaration
/// rather than answering "already present".
///
/// The gap this closes was created by closing another one.
/// `add-substate --kind table` scaffolds `IMap<int, Object>` because the
/// element type is not known when the slice is made, and tightening it to
/// `IMap<int, Task>` was hand work — fine while a state file could be
/// hand-edited. Once the guard refused that channel there was no way left, and
/// a traced run shipped `Object` because of it: the agent tried `Write`, then
/// `Edit`, was refused both times, probed `add-field`, and found it silently
/// did nothing.
void main() {
  final fx = useFixture();
  // A model to retype *to*, so the import resolution has a file to find.
  setUp(() => fx.put('models/lib/task.dart', 'class Task {}\n'));

  Future<void> ok(List<String> args) async {
    final res = await runInProcess(fx, args);
    expect(res.exitCode, 0, reason: '${args.join(' ')}\n${res.stderr}');
  }

  test(
    'without --force the field is left alone, and the way out is named',
    () async {
      await ok(['add-field', 'log_in', 'note:String?', '--no-format']);
      final res = await runInProcess(fx, [
        'add-field',
        'log_in',
        'note:int?',
        '--no-format',
      ]);
      expect(res.exitCode, 0);
      expect(
        res.stdout,
        contains('--force'),
        reason: 'a no-op has to say what would not be one',
      );
      expect(
        fx.read('business/lib/redux/log_in/models/log_in_state.dart'),
        contains('String? note'),
        reason: 'nothing changed without --force',
      );
    },
  );

  test('--force rewrites the declaration', () async {
    await ok(['add-field', 'log_in', 'note:String?', '--no-format']);
    await ok(['add-field', 'log_in', 'note:int?', '--force', '--no-format']);
    final state = fx.read('business/lib/redux/log_in/models/log_in_state.dart');
    expect(state, contains('int? note'));
    expect(state, isNot(contains('String? note')));
  });

  test('the selector getter follows, so the two cannot disagree', () async {
    await ok(['add-field', 'log_in', 'note:String?', '--no-format']);
    await ok(['add-field', 'log_in', 'note:int?', '--force', '--no-format']);
    final selectors = fx.read('business/lib/redux/selectors.dart');
    expect(selectors, contains('int? get note'));
    expect(
      selectors,
      isNot(contains('String? get note')),
      reason: 'a facade claiming String over an int field does not compile',
    );
  });

  group('the accessors derived from a retyped getter follow it', () {
    /// A `-k table` facade: the getter and the `byId` written from its type.
    Future<void> tableSubstate() async {
      await ok(['add-substate', 'tasks', '-k', 'table', '--no-format']);
    }

    /// The line `add-substate` put above `byId` until it stopped writing what
    /// the signature says; projects made before still have it.
    void documentById(String type) {
      const path = 'business/lib/redux/selectors.dart';
      final getter = '  $type byId(int id)';
      fx.put(
        path,
        fx
            .read(path)
            .replaceFirst(
              getter,
              '  /// Returns [$type] value by id\n$getter',
            ),
      );
    }

    test(
      'byId carries the map value type, and its parameter the key',
      () async {
        await tableSubstate();
        final before = fx.read('business/lib/redux/selectors.dart');
        expect(
          before,
          contains('Object byId(int id)'),
          reason: 'the scaffolded shape this is about to retype',
        );

        await ok([
          'add-field',
          'tasks',
          'table:IMap<String, Task>',
          '-d',
          'IMapConst<String, Task>({})',
          '--force',
          '--no-format',
        ]);

        final after = fx.read('business/lib/redux/selectors.dart');
        expect(after, contains('IMap<String, Task> get table'));
        expect(
          after,
          contains('Task byId(String id)'),
          reason:
              "byId indexes the table, so its types are the table's — leaving "
              'Object compiled and made every caller cast',
        );
        expect(after, isNot(contains('Object byId')));
      },
    );

    test('the Add action that fills the table follows it', () async {
      // It built an `IMap<int, Object>` to `addAll` into the retyped
      // `IMap<int, Task>` — not compiling, while doctor said ✓.
      await tableSubstate();
      await ok([
        'add-field',
        'tasks',
        'table:IMap<String, Task>',
        '-d',
        'IMapConst<String, Task>({})',
        '--force',
        '--no-format',
      ]);

      final action = fx.read(
        'business/lib/redux/tasks/actions/add_tasks_action.dart',
      );
      expect(action, contains('IList<Task> _items'));
      expect(action, contains('IMap<String, Task>.fromValues'));
      expect(action, contains('String _idOf(Task item)'));
      expect(action, contains("import 'package:models/task.dart';"));
      expect(action, isNot(contains('Object')));
    });

    test('the Add action imports the key type as well as the value', () async {
      // The retype writes the key into `IMap<K, V>.fromValues` and `K _idOf`,
      // and imported only what the value needed: `Id` undefined.
      fx.put('models/lib/id.dart', 'class Id<T> {}\n');
      await tableSubstate();
      await ok([
        'add-field',
        'tasks',
        'table:IMap<Id<Task>, Task>',
        '-d',
        'IMapConst<Id<Task>, Task>({})',
        '--force',
        '--no-format',
      ]);

      final action = fx.read(
        'business/lib/redux/tasks/actions/add_tasks_action.dart',
      );
      expect(action, contains('Id<Task> _idOf(Task item)'));
      expect(action, contains("import 'package:models/id.dart';"));
      expect(action, contains("import 'package:models/task.dart';"));
    });

    test('a hand-written Add action is named, not rewritten', () async {
      await tableSubstate();
      const mine = 'class AddTasksAction {}\n';
      fx
          .file('business/lib/redux/tasks/actions/add_tasks_action.dart')
          .writeAsStringSync(mine);
      final res = await runInProcess(fx, [
        'add-field',
        'tasks',
        'table:IMap<int, Task>',
        '-d',
        'IMapConst<int, Task>({})',
        '--force',
        '--no-format',
      ]);
      expect(res.exitCode, 0, reason: res.stderr);
      expect(res.stdout, contains('left in place'));
      expect(
        fx.read('business/lib/redux/tasks/actions/add_tasks_action.dart'),
        mine,
      );
    });

    test('and so does the doc line above it', () async {
      await tableSubstate();
      documentById('Object');
      await ok([
        'add-field',
        'tasks',
        'table:IMap<int, Task>',
        '-d',
        'IMapConst<int, Task>({})',
        '--force',
        '--no-format',
      ]);

      final after = fx.read('business/lib/redux/selectors.dart');
      expect(after, isNot(contains('/// Returns [Object] value by id')));
      expect(after, contains('[Task] value by id'));
    });

    test('a key and value of the same type do not cross', () async {
      await tableSubstate();
      const path = 'business/lib/redux/selectors.dart';
      // The state after one retype to a map whose key and value match: looking
      // the old type up in the argument list finds index 0 for both, so the
      // return type took the *key*'s replacement.
      fx
          .file(path)
          .writeAsStringSync(
            fx
                .read(path)
                .replaceFirst(
                  'IMap<int, Object> get table',
                  'IMap<int, int> get table',
                )
                .replaceFirst('Object byId(int id)', 'int byId(int id)'),
          );

      await ok([
        'add-field',
        'tasks',
        'table:IMap<String, Task>',
        '-d',
        'IMapConst<String, Task>({})',
        '--force',
        '--no-format',
      ]);

      expect(fx.read(path), contains('Task byId(String id)'));
    });

    test(
      'an accessor doc naming a type both halves share is retyped once',
      () async {
        // The value pass and the key pass both found `[int]` in
        // `/// Returns [int] value by id` and replaced it twice over one range:
        // `[Stringk]`. The line names the value; the key is not in it.
        await tableSubstate();
        const path = 'business/lib/redux/selectors.dart';
        fx
            .file(path)
            .writeAsStringSync(
              fx
                  .read(path)
                  .replaceFirst(
                    'IMap<int, Object> get table',
                    'IMap<int, int> get table',
                  )
                  .replaceFirst('Object byId(int id)', 'int byId(int id)'),
            );
        documentById('int');

        final res = await runInProcess(fx, [
          'add-field',
          'tasks',
          'table:IMap<String, Task>',
          '-d',
          'IMapConst<String, Task>({})',
          '--force',
          '--no-format',
        ]);
        expect(res.exitCode, 0, reason: res.stderr);

        final after = fx.read(path);
        expect(after, contains('/// Returns [Task] value by id'));
        expect(after, contains('Task byId(String id)'));
        expectParses(after);
      },
    );

    test('a named parameter is carried too, not left behind', () async {
      await tableSubstate();
      const path = 'business/lib/redux/selectors.dart';
      fx
          .file(path)
          .writeAsStringSync(
            fx
                .read(path)
                .replaceFirst(
                  'Object byId(int id) => table[id]!;',
                  'Object byId({required int id}) => table[id]!;',
                ),
          );

      await ok([
        'add-field',
        'tasks',
        'table:IMap<String, Task>',
        '-d',
        'IMapConst<String, Task>({})',
        '--force',
        '--no-format',
      ]);

      expect(
        fx.read(path),
        contains('Task byId({required String id})'),
        reason: 'carrying the return type and not the key half-migrates it',
      );
    });

    test('a name that merely ends in the getter is not its accessor', () async {
      await tableSubstate();
      const path = 'business/lib/redux/selectors.dart';
      fx
          .file(path)
          .writeAsStringSync(
            fx
                .read(path)
                .replaceFirst(
                  'Object byId(int id) => table[id]!;',
                  'Object byId(int id) => table[id]!;\n'
                      '  Object rowOf(int id) => _state.tasks.subtable[id];',
                ),
          );

      await ok([
        'add-field',
        'tasks',
        'table:IMap<String, Task>',
        '-d',
        'IMapConst<String, Task>({})',
        '--force',
        '--no-format',
      ]);

      expect(
        fx.read(path),
        contains('Object rowOf(int id)'),
        reason: '"subtable[" contains "table[" and is not the same collection',
      );
    });

    test('a method that does not read the getter is left alone', () async {
      await tableSubstate();
      // Somebody's own accessor over something else. It happens to be called
      // byId and to return Object; the rule is what the body reads, not what
      // the member is called.
      const path = 'business/lib/redux/selectors.dart';
      fx
          .file(path)
          .writeAsStringSync(
            fx
                .read(path)
                .replaceFirst(
                  'Object byId(int id) => table[id]!;',
                  'Object byId(int id) => table[id]!;\n'
                      '  Object mine(int id) => _state.tasks.view[id];',
                ),
          );

      await ok([
        'add-field',
        'tasks',
        'table:IMap<int, Task>',
        '-d',
        'IMapConst<int, Task>({})',
        '--force',
        '--no-format',
      ]);

      expect(fx.read(path), contains('Object mine(int id)'));
    });
  });

  test('a getter doc that names no type is left as written', () async {
    // `/// Returns points` has no `[…]` reference in it. Matched as a bare
    // substring, retyping `points` from `int` to `double` turned it into
    // `/// Returns podoubles`.
    await ok([
      'add-field',
      'log_in',
      'points:int',
      '-d',
      '0',
      '--doc',
      'Returns points',
      '--no-format',
    ]);
    await ok([
      'add-field',
      'log_in',
      'points:double',
      '-d',
      '0.0',
      '--force',
      '--no-format',
    ]);

    final selectors = fx.read('business/lib/redux/selectors.dart');
    expect(selectors, contains('double get points'));
    expect(selectors, contains('/// Returns points\n'));
    expect(selectors, isNot(contains('podoubles')));
  });

  test('a type this project defines brings its import', () async {
    // The half that made the retype useless on its own: `IMap<int, Task>`
    // without `package:models/task.dart` is a file that does not compile, and
    // the guard refuses the hand edit that would add it.
    await ok(['add-field', 'log_in', 'picked:Object?', '--no-format']);
    await ok(['add-field', 'log_in', 'picked:Task?', '--force', '--no-format']);
    final state = fx.read('business/lib/redux/log_in/models/log_in_state.dart');
    expect(state, contains('Task? picked'));
    expect(
      state,
      contains("import 'package:models/task.dart';"),
      reason: 'the models package name is read from its pubspec, not assumed',
    );
  });

  test('retyping to the same type changes nothing', () async {
    await ok(['add-field', 'log_in', 'note:String?', '--no-format']);
    final before = fx.read(
      'business/lib/redux/log_in/models/log_in_state.dart',
    );
    await ok(['add-field', 'log_in', 'note:String?', '--force', '--no-format']);
    expect(
      fx.read('business/lib/redux/log_in/models/log_in_state.dart'),
      before,
      reason: '--force is not a reason to rewrite what already agrees',
    );
  });

  test('a default is rewritten with the type it belongs to', () async {
    await ok([
      'add-field',
      'log_in',
      'count:int',
      '--default',
      '0',
      '--no-format',
    ]);
    await ok([
      'add-field',
      'log_in',
      'count:double',
      '--default',
      '0.0',
      '--force',
      '--no-format',
    ]);
    final state = fx.read('business/lib/redux/log_in/models/log_in_state.dart');
    expect(state, contains('@Default(0.0) double count'));
    expect(state, isNot(contains('@Default(0) int count')));
  });

  test('--force refuses to drop a default it was not told about', () async {
    // The silent one. Retyping rebuilds the declaration from this invocation,
    // so an `@Default(0)` the old one carried and the new one does not is
    // written away — changing what `AppState.initial()` produces for every
    // reader, with nothing in the report saying so. A nullable target does not
    // require `--default`, which is exactly where it slipped through.
    await ok([
      'add-field',
      'log_in',
      'count:int',
      '--default',
      '0',
      '--no-format',
    ]);

    final res = await runInProcess(fx, [
      'add-field',
      'log_in',
      'count:int?',
      '--force',
      '--no-format',
    ]);
    expect(res.exitCode, 64, reason: res.stdout);
    expect(res.stderr, contains('@Default'.replaceAll('@', '')));
    expect(
      fx.read('business/lib/redux/log_in/models/log_in_state.dart'),
      contains('@Default(0) int count'),
      reason: 'refused, so nothing was rewritten',
    );

    // Saying so explicitly is the way through — either keeping it or changing
    // it.
    await ok([
      'add-field',
      'log_in',
      'count:int?',
      '--default',
      '0',
      '--force',
      '--no-format',
    ]);
    expect(
      fx.read('business/lib/redux/log_in/models/log_in_state.dart'),
      contains('@Default(0) int? count'),
    );
  });

  test('a type this project defines reaches the setter action too', () async {
    // The setter was the one file of the three that never got the project-type
    // lookup: the state file and the facade both did. `final Task? picked;` in
    // a file importing only app_state.dart is an undefined name.
    await ok([
      'add-field',
      'log_in',
      'picked:Task?',
      '--action',
      '--no-format',
    ]);
    expect(
      fx.read('business/lib/redux/log_in/actions/set_picked_action.dart'),
      contains("import 'package:models/task.dart';"),
    );
  });

  test('--force does not invent a field that is not there', () async {
    // It is still `add-field`: an absent field is added, not refused, and the
    // flag changes nothing about that path.
    await ok([
      'add-field',
      'log_in',
      'fresh:String?',
      '--force',
      '--no-format',
    ]);
    expect(
      fx.read('business/lib/redux/log_in/models/log_in_state.dart'),
      contains('String? fresh'),
    );
  });
}
