---
name: frx-list-substates
description: >-
  What state slices exist and are composed into `AppState`. Answered by
  `frx list-substates` (alias `ls`).
---

# `frx list-substates`

List the substates composed into AppState (parsed via AST).

```
frx list-substates [arguments]
```

## Flags

```
-h, --help    Print this usage information.
    --json    Emit JSON ({substates:[{field,type,file}]}) instead of a table.
    --root    Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
