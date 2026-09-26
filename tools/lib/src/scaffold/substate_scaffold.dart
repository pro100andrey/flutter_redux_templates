import 'dart:io';

import '../model/selector_shape.dart';
import '../model/substate_artifact.dart';
import '../util/casing.dart';
import '../workspace/type_imports.dart';
import 'artifact_templates.dart';

/// The flavour of substate to scaffold.
enum SubstateKind {
  /// A single nullable `value` field with a `SetValueAction`.
  value,

  /// A `query` string plus an `IList<int> view` of results, with a
  /// `SetQueryAction`.
  search,

  /// A `byId` `IMap<int, Object>` table plus an `IList<int> view`, with
  /// `Add…Action` and a `Retrieve…Action` behind the wait barrier.
  table;

  static SubstateKind parse(String value) =>
      SubstateKind.values.byName(value.toLowerCase());
}

/// Produces the source files for a new AsyncRedux substate folder.
///
/// Plain string templates, for the reason [ArtifactTemplates] gives: these are
/// files a human reads and edits next, so they are written the way the
/// hand-written ones are. What a substate shares with another command — the
/// freezed preamble of a model, the setter `add-field --action` writes — is
/// asked of [ArtifactTemplates] rather than stated a second time, so the two
/// cannot come apart. `dart format` normalizes the output afterwards.
///
/// Every class it declares and every file it writes is named by [artifact],
/// which `rename`, `remove` and the refusals in `add-substate` read too — so
/// the scaffold spells nothing the rest of the CLI would have to guess at.
class SubstateScaffold {
  const SubstateScaffold(this.artifact, {this.kind = SubstateKind.value});

  final SubstateArtifact artifact;
  final SubstateKind kind;

  static const String _fic = TypeImports.fastImmutableCollections;

  String get _camel => artifact.field;

  /// Absolute file paths under [reduxDir] mapped to their contents.
  ///
  /// The state model first, then the actions — the order the plan narrates
  /// them in.
  Map<String, String> files(Directory reduxDir) => {
    artifact.stateFile(reduxDir).path: _state(),
    for (final (stem, source) in _actions())
      artifact.actionFile(reduxDir, stem).path: source,
  };

  String _state() => switch (kind) {
    SubstateKind.value => _stateLibrary(['String? value']),
    SubstateKind.search => _stateLibrary(['String? query', _view]),
    SubstateKind.table => _stateLibrary([
      '@Default(IMapConst<int, Object>({})) IMap<int, Object> table',
      _view,
    ]),
  };

  /// Each action as its stem — what [SubstateArtifact.actionFile] names a
  /// file by — and its source.
  List<(String, String)> _actions() => switch (kind) {
    SubstateKind.value => [('set_value', _setter('value'))],
    SubstateKind.search => [('set_query', _setter('query'))],
    SubstateKind.table => [
      (artifact.addActionStem.snake, _addAction()),
      (artifact.retrieveActionStem.snake, _retrieveAction()),
    ],
  };

  // --- state model ----------------------------------------------------------

  /// The `view` field `search` and `table` share: `IList<int>`, empty by
  /// default.
  static const _view = '@Default(IListConst<int>([])) IList<int> view';

  /// A `@freezed abstract class <Pascal>State` holding one `const factory`
  /// over the named [params], each a whole declaration.
  ///
  /// The imports are read off the declarations, as `add-field` reads them off
  /// the field it adds — so a param that names `IList` brings its package, and
  /// one that does not leaves it out.
  String _stateLibrary(List<String> params) {
    final type = artifact.stateType;
    final header = ArtifactTemplates.freezedHeader(
      artifact.stateName,
      json: false,
      imports: TypeImports.forAll(params),
    );
    final fields = params.length == 1
        ? '{${params.single}}'
        : '{\n${params.map((p) => '    $p,\n').join()}  }';
    return '${header}abstract class $type with _\$$type {\n'
        '  const factory $type($fields) = _$type;\n'
        '}\n';
  }

  // --- selector facade block ------------------------------------------------

  /// The `extension type Select<Pascal>(AppState _state)` block for this
  /// substate, plus the imports its getters need. Wired into the repo's
  /// `selectors.dart` facade by `SelectorsSource`, so the substate is reachable
  /// as `state.select.<field>` like every other one. Formatting is normalized
  /// by `dart format` on the edited `selectors.dart`.
  ({String block, List<String> imports}) selectorBlock() {
    final type = artifact.selectorType;
    String wrap(String body) => SelectorShape.declare(type: type, body: body);

    switch (kind) {
      case SubstateKind.value:
        return (
          block: wrap(
            '  /// Returns value\n'
            '  String? get value => _state.$_camel.value;\n',
          ),
          imports: const [],
        );
      case SubstateKind.search:
        return (
          block: wrap(
            '  /// Returns search query string\n'
            '  String? get query => _state.$_camel.query;\n\n'
            '  /// Returns search results view\n'
            '  IList<int> get view => _state.$_camel.view;\n',
          ),
          imports: const [_fic],
        );
      case SubstateKind.table:
        return (
          block: wrap(
            '  /// Returns waiting value\n'
            '  bool get isWaiting =>\n'
            '      '
            '_state.wait.isWaitingForType<${artifact.retrieveActionClass}>();'
            '\n\n'
            '  /// Returns [IMap<int, Object>] table\n'
            '  IMap<int, Object> get table => _state.$_camel.table;\n\n'
            '  /// Returns [Object] value by id\n'
            '  Object byId(int id) => table[id]!;\n\n'
            // The state declares `view`, and without a getter here the one
            // ordering a table has would be reachable only as
            // `state.<slice>.view` — the spelling this architecture's own rule
            // forbids, and the one a reducer written to that rule cannot use.
            '  /// Returns the ordered view of the table\n'
            '  IList<int> get view => _state.$_camel.view;\n',
          ),
          imports: [
            _fic,
            artifact.actionImportPath(artifact.retrieveActionStem.snake),
          ],
        );
    }
  }

  // --- actions --------------------------------------------------------------

  /// `Set<Field>Action`, which sets a single `String` [field] on this
  /// substate.
  ///
  /// [ArtifactTemplates.fieldSetter] itself: `add-substate` and
  /// `add-field --action` drop their setters into the same `actions/` folder,
  /// and one concept gets one calling convention whichever command wrote it.
  String _setter(String field) =>
      ArtifactTemplates.fieldSetter(artifact.name, Casing([field]), 'String');

  /// How the `Add<Pascal>Action` reducer reaches its own slice.
  ///
  /// `tasks.table` — through the facade — because that is how a reducer reads
  /// here and it is the only read `frx graph` can see; `state.tasks.table` is
  /// the shape the router tells an agent not to write.
  ///
  /// **Except when the name is taken.** Inside `reduce()` the `byId` and
  /// `updated` locals and the base class's `state`/`deps`/`env` are in scope,
  /// and a substate named for one of them shadows the facade getter —
  /// `byId.table` would resolve to the local `IMap` and not to the slice, and
  /// `final updated = updated.table…` reads a local before it is declared.
  /// There the qualified form is the correct one. (The action's own payload
  /// field is `_items`, which is why it is not on this list: a leading
  /// underscore is not a name a substate can have.)
  String get _tableRead =>
      const {
        'byId',
        'updated',
        'state',
        'deps',
        'env',
        'store',
      }.contains(_camel)
      ? 'state.$_camel'
      : _camel;

  /// `Add<Pascal>Action` — folds a list of items into the `byId` table.
  ///
  /// Its payload is private, and positional because a private named parameter
  /// is not a thing a caller can pass. **The name is the point.** `Action`
  /// mixes in `Selectors`, which gains a getter per substate, so a public field
  /// here collides with the facade the same command generates: an
  /// `AddItemsAction.items` over `Selectors.items` is refused by the analyzer,
  /// with `'IList<Object> Function()' isn't a valid override of`
  /// `'SelectItems Function()'`. A leading underscore cannot be a substate's
  /// camel name, so this collision is not merely unlikely, it is unreachable.
  ///
  /// `_idOf` fails loud until the caller wires in a real model type and id —
  /// and its `TODO` is the text `TableAddAction.retype` rewrites once the
  /// table is typed, so it stays as it is.
  String _addAction() {
    final action = artifact.addActionClass;
    return '''
import '$_fic';

${ArtifactTemplates.actionImports}
class $action extends Action {
  $action(this._items);

  final IList<Object> _items;

  @override
  AppState reduce() {
    final byId = IMap<int, Object>.fromValues(values: _items, keyMapper: _idOf);
    final updated = $_tableRead.table.addAll(byId);
    return state.copyWith.$_camel(table: updated);
  }

  // TODO(frx): replace `Object` with your model type and return its int id.
  int _idOf(Object item) => throw UnimplementedError(
    '$action._idOf: map your model to its int id',
  );
}
''';
  }

  /// `Retrieve<Pascal>Action` — an async action behind the wait barrier.
  ///
  /// The barrier comes from the `WaitingAction` mixin rather than a
  /// hand-written `before()`/`after()` pair over an enum flag. Two spellings
  /// of one idea is one too many: the template's own waiting actions all mix
  /// it in, `add-action -k waiting` scaffolds it, and the reader is
  /// `isWaitingForType<T>()` — keyed on the action, so no enum has to exist to
  /// name the thing being waited for.
  String _retrieveAction() =>
      '''
${ArtifactTemplates.actionImports}
class ${artifact.retrieveActionClass} extends Action with WaitingAction {
  @override
  Future<AppState?> reduce() => Future.value(state);
}
''';
}
