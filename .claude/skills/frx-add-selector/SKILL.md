---
name: frx-add-selector
description: >-
  A value computed from state rather than stored in it — a count, a
  filtered list, a derived flag; anything a screen reads that the state
  does not hold directly. Wired by `frx add-selector` (alias `asel`). Do
  NOT hand-write this artifact or edit the files it wires — run the
  command.
paths:
  - "business/lib/redux/selectors.dart"
---

# `frx add-selector`

Add a computed getter to a substate's Select<Pascal> selector.

```
frx add-selector <substate> <name>
```

## What a selector is here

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

The facade is the `Selectors` mixin, and mixing it in is the only way in:

- a reducer, because `Action` mixes it in — `login.email`
- a connector's `_Factory`, for the same reason

There is no root type and no `state.select` hop. There were both, plus a
`Select` extension type carrying the same getter list as the mixin, and nothing
in the template ever called them — so adding a slice cost two parallel lists,
one of which was unreachable.

A value that spans slices belongs to `SelectComposites`, on the facade itself —
not inside one of the slices. The template's own member there is `isBusy`, the
fold the modal barrier reads; one that read two slices would look like this:

```dart
extension SelectComposites on Selectors {
  bool get canSubmit => session.isAvailable && !login.isBusy;
}
```

That works because `Selectors` has every slice in scope. A `SelectX` does not
reach its siblings, and in the whole template not one of them tried to. Write
one only for a reader that exists: a selector nothing reads compiles, passes the
audit, and the template shipped one for months.

`doctor` reports a selector declared anywhere but the facade
(`selector-outside-facade`), so the file is the convention, not a habit.

## Before you run it

- `--expr` is the getter body and defaults to reading the state field of
  the same name; `--type` tightens the return type from `Object?`; `--doc`
  puts a comment above it. No codegen — selectors are hand code.
- A selector the graph found no reader of is not a defect: the graph misses
  some readers, and in a template a selector can be API for whoever builds
  on it.

## Flags

```
-h, --help           Print this usage information.
    --dry-run        Show the planned changes without writing.
    --diff           Print a unified diff of the change.
    --[no-]format    Run `dart format` on the changed files.
                     (defaults to on)
    --json           Emit the changeset as JSON instead of the human report (with --dry-run it is marked not applied).
    --root           Repo root to search from.
-t, --type           The getter return type. Tighten it from the default.
                     (defaults to "Object?")
-e, --expr           The getter body expression. Defaults to reading the state field of the same name (`_state.<substate>.<name>`).
    --doc            What the getter answers, in words: written as a `///` comment above it. None is written without it.
```

`--dry-run` prints the plan and keeps nothing; `--json` prints the
changeset as data, its `warnings` being what the human report marks ⚠. A
non-zero exit means none of it landed.

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
