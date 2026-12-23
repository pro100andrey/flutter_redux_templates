---
name: frx-remove
description: >-
  Deleting any artifact — a state slice, a field on one, a screen, an
  action, a model, a widget, a connector, a service — with everything that
  points at it. Wired by `frx remove` (alias `rm`). Do NOT hand-write this
  artifact or edit the files it wires — run the command.
---

# `frx remove`

Remove an artifact: delete its files and unwire it (AST).

```
frx remove <name> [--kind <kind>] --apply
```

## Before you run it

- Previews by default; `--apply` is what touches disk.
- The kind is auto-detected; pass `--kind` only when the name matches more
  than one, and `--state` when an action name is used under more than one
  substate. An ambiguous name exits 64 naming the flag that picks one.
- A **field** is the exception: it is never auto-detected, so it is `--kind
  field` every time, plus `--state` unless one slice alone has a field of
  that name. It takes the factory parameter, the `Select…` getter and the
  `Set<Field>Action` together — and it is the only way out of a field,
  since the state file refuses a hand edit. A **selector** is asked for the
  same way, `--kind selector`, named as `frx graph` prints it
  (`selector:SelectTheme.mode`) or as `SelectTheme.mode`.
- Removing a field is **refused** while something still reads it — a
  computed getter on the state class, a hand-written selector over it.
  Rewrite those first: a selector body is yours to edit, so that is the end
  you start from. Actions that merely assign the field are named in the
  plan and left alone; fix them after.
- Reach for it instead of `rm`, which deletes the file you name and leaves
  the rest of the set: a service's dispatcher, a model's `.freezed.dart`
  and `.g.dart` — and those two stop the package compiling once their
  source is gone.
- It deletes the artifact and unwires what registered it. It does not
  rewrite the code that used it, but names it: each file left importing,
  naming or reading what goes is a ⚠ warning in the plan (and in `--json`'s
  `warnings`), marked as what will not compile. Fixing those is yours; run
  the audit after.

## Flags

```
-h, --help                 Print this usage information.
    --diff                 Print a unified diff of the change.
    --[no-]format          Run `dart format` on the changed files.
                           (defaults to on)
    --json                 Emit the changeset as JSON instead of the human report (without --apply it is marked not applied).
    --root                 Repo root to search from.
-b, --[no-]build-runner    Run build_runner in the artifact's package after writing.
-k, --kind                 Force the target kind (default: auto-detect).
                           [substate, page, field, selector, action, model, widget, connector, service]
-s, --state                For --kind action / field: the substate that owns it, when the name is used under more than one.
-a, --apply                Apply the removal (delete files + unwire). Without it the plan is only previewed.
```

Without `--apply` it prints the plan and writes nothing; `--json` prints
the changeset as data, its `warnings` being what the human report marks ⚠.
A non-zero exit means none of it landed — except a `-b` build that fails
after the write: the files stay written, `--json` still reports them with
`build.failed`, and the exit is build_runner's code (70 when `dart` could
not start).

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
