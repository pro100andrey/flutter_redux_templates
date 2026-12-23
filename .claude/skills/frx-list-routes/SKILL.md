---
name: frx-list-routes
description: >-
  What routes the router registers. Answered by `frx list-routes` (alias
  `lr`).
---

# `frx list-routes`

List the routes registered in AppRouter (parsed via AST).

```
frx list-routes [arguments]
```

## Flags

```
-h, --help    Print this usage information.
    --json    Emit JSON ({routes:[{route,path,connector}]}) instead of a table.
    --root    Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
