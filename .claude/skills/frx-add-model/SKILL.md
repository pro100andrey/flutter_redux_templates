---
name: frx-add-model
description: >-
  A data shape the app passes around — a freezed model, or a sealed union
  when the value is one of several cases. Wired by `frx add-model` (alias
  `am`). Do NOT hand-write this artifact or edit the files it wires — run
  the command.
---

# `frx add-model`

Scaffold a freezed model (or sealed union) in the models package.

```
frx add-model <name> [--serializable] [-c <case> …]
```

## Before you run it

- It writes `factory Task({required int id})` and stops. **The fields are
  yours to add**, by hand, in the factory it wrote — `add-field` is for a
  substate's state class and refuses a model. Then run `build_runner` in
  `models`, or nothing compiles: a freezed model is half generated.
- `-c <case>` twice or more makes it a sealed union with one factory per
  case. Three answers as three cases beat a nullable field with a flag
  beside it.

## Flags

```
-h, --help                 Print this usage information.
    --dry-run              Show the planned changes without writing.
-f, --force                Overwrite existing files.
    --[no-]format          Run `dart format` on the changed files.
                           (defaults to on)
    --json                 Emit the changeset as JSON instead of the human report (with --dry-run it is marked not applied).
    --root                 Repo root to search from.
-b, --[no-]build-runner    Run build_runner in the artifact's package after writing.
    --serializable         Also generate fromJson/toJson (adds the .g.dart part).
-c, --case                 Union case name (repeatable, ≥2) — makes the model a sealed union with one factory per case, e.g. -c loading -c success.
```

`--dry-run` prints the plan and keeps nothing; `--json` prints the
changeset as data, its `warnings` being what the human report marks ⚠;
`--force`: overwrite existing files. A non-zero exit means none of it
landed — except a `-b` build that fails after the write: the files stay
written, `--json` still reports them with `build.failed`, and the exit is
build_runner's code (70 when `dart` could not start).

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
