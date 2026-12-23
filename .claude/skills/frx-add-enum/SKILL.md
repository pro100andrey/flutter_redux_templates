---
name: frx-add-enum
description: >-
  A fixed set of values — a status, a priority, a mode. Wired by `frx
  add-enum` (alias `ae`). Do NOT hand-write this artifact or edit the files
  it wires — run the command.
---

# `frx add-enum`

Scaffold a plain enum in the models package.

```
frx add-enum <name> -v <value> [-v <value> …]
```

## Before you run it

- It writes into the `models` package. A project created without it is
  refused with the line that puts it back, `frx add-package models`.

## Flags

```
-h, --help           Print this usage information.
    --dry-run        Show the planned changes without writing.
-f, --force          Overwrite existing files.
    --[no-]format    Run `dart format` on the changed files.
                     (defaults to on)
    --json           Emit the changeset as JSON instead of the human report (with --dry-run it is marked not applied).
    --root           Repo root to search from.
-v, --value          An enum value (repeatable, ≥1), e.g. -v pending -v done.
```

`--dry-run` prints the plan and keeps nothing; `--json` prints the
changeset as data, its `warnings` being what the human report marks ⚠;
`--force`: overwrite existing files. A non-zero exit means none of it
landed.

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
