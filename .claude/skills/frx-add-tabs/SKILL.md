---
name: frx-add-tabs
description: >-
  A tabbed shell — several screens living under one tab bar, as a nested
  route. Wired by `frx add-tabs` (alias `at`). Do NOT hand-write this
  artifact or edit the files it wires — run the command.
---

# `frx add-tabs`

Scaffold an AutoTabsScaffold shell + tab pages and wire the nested route.

```
frx add-tabs <name> --tab <t1> --tab <t2> …
```

## Before you run it

- The suffix is optional and idempotent: `Main` and `MainPage` scaffold the
  same artifact. Do not strip it yourself, and do not add it — pass the
  name as you have it. `frx remove` reads the same rule, so whichever
  spelling created it removes it.
- Each tab is a page of its own name: a tab given twice, or named like the
  shell (`add-tabs main -t main`), is refused.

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
-t, --tab                  A tab page name (repeatable, ≥2), e.g. -t home -t profile.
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
