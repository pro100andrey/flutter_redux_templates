---
name: frx-doctor
description: >-
  Checking the project is still consistent — after hand edits, after a
  deletion, or before calling something done. Answered by `frx doctor`
  (alias `dr`).
---

# `frx doctor`

Audit the project for wiring drift, ungenerated code and misplaced declarations.

```
frx doctor [arguments]
```

## Before you run it

- It finds wiring drift, ungenerated code and misplaced declarations — what
  the Dart analyzer cannot know. Run both. For the wiring of one file just
  edited, `frx check <file>` answers sooner, and says nothing when it is
  whole.
- `--fix` repairs what is safe to repair: runs codegen, regenerates
  `docs/flows` and the skills, and removes a substate folder only when
  `AppState` composes it neither by field name nor by type and it holds
  nothing but build_runner output. A folder holding a state file `AppState`
  does not compose is a warning with no fix — wire it back, or `frx remove
  <x> --kind substate`, which previews. Placement findings never auto-fix —
  a deliberately placed file is the false positive being accepted.

## Flags

```
-h, --help    Print this usage information.
    --fix     Repair auto-fixable findings: run build_runner for missing parts, remove orphan substate folders, regenerate docs/flows and rewrite .claude/skills. It applies without a preview — `frx update-skills --dry-run --diff` is the one that shows the skill changes first.
    --json    Emit findings as JSON ({findings:[{severity,message,file,fix,rule,line?,column?}]}) instead of the report. line/column are 1-based and present only for a finding about a declaration. Read-only (ignores --fix).
    --root    Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
