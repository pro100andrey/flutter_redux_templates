import 'package:test/test.dart';
import 'package:tools/src/scaffold/table_add_action.dart';

import 'support/parses.dart';

/// The `Add<Pascal>Action` a table substate is scaffolded with, in the shape
/// the retype recognises: the three `Object` placeholders.
const _action = '''
import 'package:async_redux/async_redux.dart';
import 'package:fast_immutable_collections/fast_immutable_collections.dart';

import '../../app_state.dart';

class AddTasksAction extends ReduxAction<AppState> {
  AddTasksAction(this._items);

  final IList<Object> _items;

  @override
  AppState reduce() => state.copyWith(
    tasks: state.tasks.copyWith(
      table: state.tasks.table.addAll(
        IMap<int, Object>.fromValues(values: _items, keyMapper: _idOf),
      ),
    ),
  );

  // TODO(frx): replace `Object` with your model type and return its int id.
  int _idOf(Object item) => throw UnimplementedError();
}
''';

void main() {
  group('tableTypes', () {
    test('splits a map into its key and value', () {
      expect(TableAddAction.tableTypes('IMap<int, Task>'), (
        key: 'int',
        value: 'Task',
      ));
      expect(TableAddAction.tableTypes('IMap<int, IList<Task>>'), (
        key: 'int',
        value: 'IList<Task>',
      ));
    });

    test('a generic key is a key like any other', () {
      // The pattern refused any `<` in the key, so a table keyed on a generic
      // id type had no action to follow its retype.
      expect(TableAddAction.tableTypes('IMap<Id<Task>, Task>'), (
        key: 'Id<Task>',
        value: 'Task',
      ));
    });

    test('a comma inside a record or a function type splits nothing', () {
      // Split on every depth-0 comma outside `<>` alone, `(int, String)` was
      // two arguments, the map had three, and the action was silently left
      // building the placeholder.
      expect(TableAddAction.tableTypes('IMap<int, (int, String)>'), (
        key: 'int',
        value: '(int, String)',
      ));
      expect(TableAddAction.tableTypes('IMap<int, ({int a, int b})>'), (
        key: 'int',
        value: '({int a, int b})',
      ));
      expect(
        TableAddAction.tableTypes('IMap<int, void Function(int, String)>'),
        (key: 'int', value: 'void Function(int, String)'),
      );
    });

    test('anything but a map has no action shape', () {
      expect(TableAddAction.tableTypes('IList<Task>'), isNull);
      expect(TableAddAction.tableTypes('IMap<int, Task>?'), isNull);
      expect(TableAddAction.tableTypes('IMapOfSets<int, Task>'), isNull);
    });
  });

  group('retype', () {
    test('several imports each land in sorted position', () {
      // Both sort after the last package import, so computed against one
      // parse they aim at one offset, and their order was whichever way the
      // tie broke.
      final out = TableAddAction.retype(
        _action,
        key: 'int',
        value: 'Task',
        imports: const ['package:models/task.dart', 'package:models/tag.dart'],
      )!;
      final tag = out.indexOf("import 'package:models/tag.dart';");
      final task = out.indexOf("import 'package:models/task.dart';");
      expect(tag, greaterThan(0));
      expect(task, greaterThan(tag), reason: out);
      expect(
        out.indexOf("import '../../app_state.dart';"),
        greaterThan(task),
        reason: 'the relative block stays below the package one',
      );
      expectParses(out);
    });

    test('an import already there is not added twice', () {
      final out = TableAddAction.retype(
        _action,
        key: 'int',
        value: 'Task',
        imports: const [
          'package:fast_immutable_collections/fast_immutable_collections.dart',
        ],
      )!;
      expect(
        'fast_immutable_collections.dart'.allMatches(out),
        hasLength(1),
      );
    });
  });
}
