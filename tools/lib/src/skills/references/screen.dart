/// A screen: its connector, its route, its tabs and the hop to it.
const screenReference = '''
# A screen: page, connector, tabs, navigation

## The connector

Three classes in one file under `app/lib/connectors/`, two of them private. The
public one carries `@RoutePage()` and does nothing but wire the other two:

```dart
@RoutePage()
class LogInPageConnector extends StatelessWidget {
  const LogInPageConnector({super.key});

  @override
  Widget build(BuildContext context) => StoreConnector<AppState, _Vm>(
    debug: this,
    vm: () => _Factory(this),
    builder: (context, vm) => LogInPage(email: vm.email, theme: vm.theme),
  );
}
```

The factory reads the store. `with Selectors` is what lets it say `login.email`
instead of reaching into the state, and it is where a dispatch is bound to a
callback:

```dart
class _Factory extends VmFactory<AppState, LogInPageConnector, _Vm>
    with Selectors {
  _Factory(super._connector);

  @override
  _Vm fromStore() => _Vm(
    email: FieldVm(
      value: login.email,
      validator: emailValidator,
      onChanged: (v) => dispatchSync(SetEmailAction(v)),
    ),
    onPressedLogIn: () => dispatchAndWait(LogInWithEmailAction()),
    onPressedRegister: () => dispatch(GoAction.push(const RegistrationRoute())),
  );
}
```

The view-model holds what the dumb widget needs, and `equals:` names **only the
fields that carry data**:

```dart
class _Vm extends Vm {
  _Vm({required this.email, required this.onPressedLogIn})
    : super(equals: [email]);

  final FieldVm<String?> email;
  final VoidCallback onPressedLogIn;
}
```

A callback is a fresh closure every build, so listing one in `equals:` makes the
view-model unequal to itself and the connector rebuilds on every dispatch. That
is why a value and the callback that changes it travel together as `FieldVm`
(or `ChoiceVm`, when the value comes from a finite set): its `props` deliberately
omit the closures, so the value can be compared and the behaviour cannot break
the comparison.

**Which dispatch:** `dispatchSync` for a synchronous setter, `dispatchAndWait`
when the next step depends on the result, `dispatch(GoAction.push(...))` for
navigation. Connectors never touch the router directly.

This file is also the seam between the domain and the screen: `ui` depends on
neither `models` nor `business`, so an enum, a `DateTime` or a domain object
becomes a primitive, a formatted string or a `ui`-local render model **here**,
before it is handed over. How that model is built and compared is in
[widget.md](widget.md).

## `frx add-page`

- It wires the page, its `@RoutePage()` connector, the `AutoRoute` entry and
  auth-area membership (`--public`). Navigation **to** it is a separate decision:
  `frx add-nav`.
- `--param name:type` becomes both a `/:name` path segment and a constructor
  field. Two params that are one field (`user_id`, `userId`) are refused, and so
  are `vm` and `context`, which the connector's builder and the page bind.

## `frx add-connector`

- It connects a widget that **already exists** — `add-widget` first. It finds it
  by its class or its file name, wherever `--dir` put it, imports the file and
  builds the class the file declares, which the kind may have suffixed:
  `frx add-connector pin` over `-k field` builds `PinFormField`.
- It reads the widget's constructor and writes everything that follows from it:
  the fields of the `_Vm`, `equals:`, and what the builder passes on. **Yours is
  where each value comes from**: `fromStore` has a `TODO` per field, and until
  then the analyzer names each one as a missing argument. A render model the
  widget calls `vm` is a field named after the connector; a parameter with a
  default keeps it; a parameter that is itself a widget is built in the builder.
- When a name answers to more than one widget it exits 64 and lists one
  `frx add-connector <folder>/<file>` per candidate. Run the one you meant.
- Converting a domain value here means **naming its type here**, and `app` does
  not depend on `models` out of the box. Add `models` to `app/pubspec.yaml` and
  run `flutter pub get`; `frx add-package` creates a workspace member and does
  not draw a dependency edge between two that exist.

## `frx add-nav`

Five edits across two packages, four of which alone leave code that does not
compile. `--kind` picks the `GoAction` factory: `push`, `replace` or `navigate`.

## `frx add-tabs`

Each tab is a page of its own name: a tab given twice, or named like the shell
(`frx add-tabs main -t main`), is refused.
''';
