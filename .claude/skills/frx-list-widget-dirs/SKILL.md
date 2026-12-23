---
name: frx-list-widget-dirs
description: >-
  Where widgets already live, before inventing a folder for a new one.
  Answered by `frx list-widget-dirs` (alias `lwd`).
---

# `frx list-widget-dirs`

List the ui/lib folders that hold widgets (add-widget --dir).

```
frx list-widget-dirs [arguments]
```

## Flags

```
-h, --help    Print this usage information.
    --json    Emit JSON ({dirs:[…], home:{kind:dir}}) instead of a list.
    --root    Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
