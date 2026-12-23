---
name: frx-rename
description: >-
  Renaming a state slice or a screen — files, classes and every wiring
  reference. Wired by `frx rename` (alias `mv`). Do NOT hand-write this
  artifact or edit the files it wires — run the command.
---

# `frx rename`

Rename a substate or page — files, classes, and all wiring references.

```
frx rename <old> <new> [--kind substate|page] --apply
```

## Before you run it

- Previews by default; `--apply` is what touches disk. Identifiers move off
  the parse tree, so a name inside a persistence key survives untouched.
- It rewrites only the packages that can see the artifact — the one
  declaring it and every package that depends on that one, by pubspec. A
  same-named string or class in a package that cannot import it is left
  alone, as it should be.

## Flags

```
-h, --help                 Print this usage information.
    --diff                 Print a unified diff of the change.
    --[no-]format          Run `dart format` on the changed files.
                           (defaults to on)
    --json                 Emit the changeset as JSON instead of the human report (without --apply it is marked not applied).
    --root                 Repo root to search from.
-b, --[no-]build-runner    Run build_runner in the artifact's package after writing.
-k, --kind                 Force the target kind (default: auto-detect from what is wired).
                           [substate, page]
-a, --apply                Apply the rename (move files + rewrite references). Without it the plan is only previewed.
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
