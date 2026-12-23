---
name: frx-add-retrofit
description: >-
  An HTTP API client — endpoints against a base URL. Wired by `frx
  add-retrofit` (alias `ar`). Do NOT hand-write this artifact or edit the
  files it wires — run the command.
---

# `frx add-retrofit`

Scaffold a Retrofit @RestApi client in the http_client package.

```
frx add-retrofit <name>
```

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
