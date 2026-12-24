/// A slice, its fields and its selectors.
const stateReference = r'''
# State: a slice, its fields, its selectors

## A slice: `frx add-substate`

The store holds one immutable `AppState`. It is never edited — a reducer returns
a new one. `AppState` is a `@freezed` class composing the slices, and every slice
has an entry in `initial()`:

```dart
@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    required LoginState login,
    required ThemeState theme,
    required Wait wait,
  }) = _AppState;

  factory AppState.initial() => const AppState(
    login: LoginState(),
    theme: ThemeState(),
    wait: Wait.empty,
  );
}
```

`wait` is async_redux's own barrier registry, not a slice of this app. Leave it
alone — actions raise and clear it through the `WaitingAction` mixin.

A slice is a `@freezed` class of its own, at
`business/lib/redux/<slice>/models/<slice>_state.dart`. Every field is nullable
or carries `@Default(…)`, because the state is constructed with no arguments,
and collections are `IList` / `IMap` / `ISet` — value equality is what stops a
connector rebuilding on an identical list.

**`--kind` picks the shape.** Ask which before scaffolding: changing it later is
a rewrite.

- `value` — one `String? value`, plus `SetValueAction`
- `search` — a `String? query` and an `IList<int> view` of results, plus
  `SetQueryAction`
- `table` — an `IMap<int, Object> table` and an `IList<int> view` over it, plus
  `Add…Action` / `Retrieve…Action`

```dart
@freezed
abstract class TodosState with _$TodosState {
  const factory TodosState({
    @Default(IMapConst<int, Object>({})) IMap<int, Object> table,
    @Default(IListConst<int>([])) IList<int> view,
  }) = _TodosState;
}
```

- It wires the `AppState` field *and* its `initial()` entry, the selectors
  facade and the change log. What dispatches its starter actions is yours.
- Every action mixes in a getter per slice, so a slice cannot be named like a
  member an action already has — `value`, `store`, a project action's `locale`.
  The command refuses such a name and says whose member it is; pick another.

The slice is never read directly. The command writes its getters into the
selector facade, so a screen says `todos.view` and so does a reducer —
`_state.todos.view` appears only inside the facade itself.

## A field: `frx add-field`

The shape of a slice you just created is made of these too: each field is one
command, not a file you open and type. Adding one is three coordinated edits,
and the command makes all three.

**1. The factory.** A non-nullable type **requires** `--default`, because the
state is constructed with no arguments:

```dart
const factory TodosState({
  @Default(IMapConst<int, Object>({})) IMap<int, Object> table,
  @Default(IListConst<int>([])) IList<int> view,
  DateTime? dueAt,
}) = _TodosState;
```

A collection is `IList` / `IMap` / `ISet`, and the import comes with it. `List`
and `Map` compare by identity, so a connector would rebuild on an identical one.

**2. The getter on the facade**, so anything can read the field without knowing
where it sits:

```dart
DateTime? get dueAt => _state.todos.dueAt;
```

`--no-selector` skips it. Rarely what you want: a field a connector cannot read
is half-wired, and it is this getter that makes the read visible to `frx graph`.

**3. A setter action**, with `--action`; one that exists is never overwritten:

```dart
class SetDueAtAction extends Action {
  SetDueAtAction(this.value);

  final DateTime? value;

  @override
  AppState reduce() => state.copyWith.todos(dueAt: value);
}
```

That `state.copyWith.<slice>(<field>: …)` form is how every write to a slice is
spelled — not `state.copyWith(todos: state.todos.copyWith(…))`.

- `--doc "…"` says what the field is, as a `///` comment above the field and
  above its getter. Say what the name does not — a unit, who sets it, what null
  means; without the flag there is no comment, which is right for `email`.
- A field already there is skipped, not retyped, and said as a ⚠ warning.
  `--force` is what retypes it.
- Taking one out is `frx remove <field> --kind field --state <slice>`. It takes
  the factory parameter, the getter and the `Set<Field>Action` together, and
  prunes an import nothing else needs.

## A selector: `frx add-selector`

Not a function, and nothing to memoise. async_redux's own documentation teaches
selector functions cached with `cache1` / `cache2`; this template has none of
that. A selector is a getter on an `extension type` over `AppState`, so reading
one is a field access, and all of them live in a single file,
`business/lib/redux/selectors.dart`:

```dart
extension type SelectLogin(AppState _state) {
  String? get email => _state.login.email;

  String? get password => _state.login.password;
}
```

The facade is the `Selectors` mixin, and mixing it in is the only way in: a
reducer has it because `Action` mixes it in, a connector's `_Factory` for the
same reason. Both say `login.email`. There is no root type and no `state.select`
hop.

A value that spans slices belongs to `SelectComposites`, on the facade itself —
not inside one of the slices, which do not reach their siblings:

```dart
extension SelectComposites on Selectors {
  bool get canSubmit => session.isAvailable && !login.isBusy;
}
```

- `--expr` is the getter body and defaults to reading the state field of the
  same name; `--type` tightens the return type from `Object?`; `--doc` puts a
  comment above it. No codegen — selectors are hand code, and one too long for
  `--expr` is written in the file.
- Write one only for a reader that exists: a selector nothing reads compiles and
  passes the audit. One the graph found no reader of is not a defect, though —
  the graph misses some readers.
- `doctor` reports a selector declared anywhere but the facade
  (`selector-outside-facade`), so the file is the convention, not a habit.
''';
