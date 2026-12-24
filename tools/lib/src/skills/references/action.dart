/// An action: the class, its body and its mixins.
const actionReference = '''
# An action: `frx add-action`

An action is a class with a `reduce()` method. You dispatch it; the store calls
`reduce()` and replaces the state with what it returns. Returning `null` means
"no state change" — the action still ran, and observers still see it.

Actions extend **`Action`**, not `ReduxAction<AppState>`. The base lives in
`business/lib/redux/common/action.dart` and is what gives a reducer its three
tools:

```dart
abstract class Action extends ReduxAction<AppState> with Selectors {
  AppDependencies get deps => store.dependencies! as AppDependencies;
  Environment get env => store.environment! as Environment;
}
```

- `Selectors` — the selector facade, so state is read as `login.email`
- `deps` — injected services
- `env` — base URL, prod/dev

**Synchronous.** Parameters arrive through the constructor as `final` fields;
the write is freezed's nested `copyWith`:

```dart
class SetEmailAction extends Action {
  SetEmailAction(this.value);

  final String? value;

  @override
  AppState reduce() => state.copyWith.login(email: value);
}
```

**Asynchronous.** `Future<AppState?> reduce() async`, and every path must
`await` before it returns a state: one that does not returns a future already
complete, and a write that lands in between is put back. Reads go through the
facade — `login.email`, never `state.login.email`:

```dart
class LogInWithEmailAction extends Action with WaitingAction {
  @override
  Future<AppState> reduce() async {
    await _request(email: login.email!, password: login.password!);

    return state.copyWith(login: const LoginState());
  }
}
```

How it is dispatched, and what a screen asks while it runs, is in
[async-redux.md](async-redux.md).

## Mixins

- **They conflict, and the conflict is an analyzer error.** async_redux makes
  groups mutually exclusive by colliding on a private member, so `dart analyze`
  reports `private_collision_in_mixin_application`. The compiler does not —
  `flutter test` on such a file runs, and an `assert` inside async_redux throws
  on the first dispatch, in a debug build only. Ask `frx list-mixins` which
  exclude which and let the scaffolder write the `with` clause; it refuses a bad
  pair up front.
- **The order of a `with` clause is load-bearing**, and getting it wrong is not a
  compile error. Dart runs one `after()` — the last mixin's — so a mixin that
  overrides it without `super.after()` ends the chain, the wait barrier never
  comes down, and the button reading `isWaiting` stays dead for the session.
  Every mixin async_redux ships today chains; the rule is for the next one that
  does not: `WaitingAction` goes **last**.

  ```dart
  class SendVoiceAction extends Action with WaitingAction, NonReentrant {}  // fragile
  class SendVoiceAction extends Action with NonReentrant, WaitingAction {}  // right
  ```

  `frx add-action` writes the second, `frx list-mixins` says which mixins end the
  chain, and `frx doctor` reports a clause that has it wrong. `BlockingAction` is
  the one exception, and Dart enforces it — it is declared `on WaitingAction`, so
  it follows it and overrides nothing.
- `-k waiting` also adds the substate's `isWaiting` getter, on the same ground as
  a field's getter: a waiting action a page cannot ask about is half-wired.
''';
