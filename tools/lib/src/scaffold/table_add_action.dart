import '../ast/import_edits.dart';
import '../redux/selector_accessors.dart' show typeArgumentsOf;

/// The `Add<Pascal>Action` a table substate is scaffolded with, retyped to
/// what its table now holds.
///
/// `add-substate -k table` writes the table as `IMap<int, Object>` and the
/// action that fills it in the same placeholder, and the way to name the model
/// is `add-field <slice> 'table:IMap<int, Task>' --force`. That retyped the
/// state and the facade and left the action building an `IMap<int, Object>`
/// to `addAll` into an `IMap<int, Task>` — which does not compile, while
/// doctor said ✓. The action is scaffolding frx wrote in a shape it knows, so
/// it follows; one that no longer has that shape is somebody's, and is left.
abstract final class TableAddAction {
  const TableAddAction._();

  /// `IMap<K, V>` split into its key and value types, or null for anything
  /// else — a table typed some other way has no action shape to follow.
  ///
  /// Split by depth, as the facade's accessors are: `IMap<Id<Task>, Task>`
  /// has a key with a `<` in it, and a pattern that refused one left the
  /// action behind.
  static ({String key, String value})? tableTypes(String type) {
    final trimmed = type.trim();
    final args = trimmed.startsWith('IMap<') ? typeArgumentsOf(trimmed) : null;
    return args == null || args.length != 2
        ? null
        : (key: args[0], value: args[1]);
  }

  /// [source] with its placeholders retyped to [key] and [value], and
  /// [imports] added where missing — or null when [source] carries none of the
  /// scaffold's placeholders any more.
  static String? retype(
    String source, {
    required String key,
    required String value,
    List<String> imports = const [],
  }) {
    if (!_placeholders.any((p) => p.hasMatch(source))) {
      return null;
    }

    final retyped = source
        .replaceAll(_items, 'IList<$value> _items')
        .replaceAll(_byId, 'IMap<$key, $value>.fromValues')
        .replaceAll(_idOf, '$key _idOf($value item)')
        .replaceAll(
          '// TODO(frx): replace `Object` with your model type and return its '
              'int id.',
          '// TODO(frx): return the $key id of a $value.',
        );

    return addImports(retyped, imports).source;
  }

  static final _items = RegExp(r'IList<\s*Object\s*>\s+_items');
  static final _byId = RegExp(r'IMap<\s*int\s*,\s*Object\s*>\s*\.fromValues');
  static final _idOf = RegExp(r'int\s+_idOf\(\s*Object\s+item\s*\)');
  static final List<RegExp> _placeholders = [_items, _byId, _idOf];
}
