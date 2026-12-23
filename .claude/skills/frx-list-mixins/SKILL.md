---
name: frx-list-mixins
description: >-
  Which action mixins imply what, and which exclude which — before passing
  a second `--mixin`. Answered by `frx list-mixins` (alias `lm`).
---

# `frx list-mixins`

The action mixins, what they imply and what they exclude.

```
frx list-mixins [arguments]
```

## Flags

```
-h, --help    Print this usage information.
    --json    Emit JSON ({mixins:[{name,clause,summary,implies,conflictsWith,swallowsAfter}]}) instead of a table.
    --root    Repo root (accepted for consistency).
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
