---
name: frx-batch
description: >-
  Several artifacts at once — a whole feature's worth of state, screens and
  actions, wired together. Wired by `frx batch` (alias `bat`). Do NOT
  hand-write this artifact or edit the files it wires — run the command.
---

# `frx batch`

Wire a declared list of artifacts in one transaction (file or stdin).

```
frx batch <file.json>|- [--dry-run]
```

## Before you run it

- One rollback boundary where eight invocations are eight boundaries: a
  failure at the fifth intent leaves nothing of the first four.
- Intents apply **in the order written** and fail loudly — `add-action`
  refuses a substate that is not there — so a prerequisite comes first.
  Nothing is reordered for you, on purpose.
- Creation commands only. `rename` and `remove` are refused, and an intent
  carrying `--dry-run`, `--json`, `--build-runner` or `--format` is refused
  too: those decide whether the batch writes. `false` for a flag with no
  negation means the flag left off.
- With `-b`, every package it wrote is built once, dependencies first, and
  a failed build does not stop the rest: the report says how each went, and
  the exit is the first failure's code over files that stay written.

## Flags

```
-h, --help                 Print this usage information.
    --dry-run              Report the combined plan without keeping it. The batch is applied and unwound — see the note in the README.
-b, --[no-]build-runner    Run build_runner once after the batch, in each package it wrote.
    --[no-]format          Run `dart format` once on everything the batch wrote.
                           (defaults to on)
    --json                 Emit the changeset as JSON instead of the human report (with --dry-run it is marked not applied).
    --root                 Repo root to search from.
```

`--dry-run` prints the plan and keeps nothing; `--json` prints the
changeset as data, its `warnings` being what the human report marks ⚠. A
non-zero exit means none of it landed — except a `-b` build that fails
after the write: the files stay written, `--json` still reports them with
`build.failed`, and the exit is build_runner's code (70 when `dart` could
not start).

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
