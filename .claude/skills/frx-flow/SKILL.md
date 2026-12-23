---
name: frx-flow
description: >-
  What actually happens when the user taps something, how the screens
  connect, or refreshing the generated flow docs. Answered by `frx flow`
  (alias `fl`).
---

# `frx flow`

Diagram use cases and navigation (mermaid) from the AST.

```
frx flow <page> [--doc] | frx flow --routes | --md
```

## Before you run it

- `--md` writes `docs/flows/`; `--check` verifies it is current and exits 1
  when not. Never hand-edit that folder.
- An action matched by class name alone — no import said which file — is a
  guess, and marked as one: `"inferred": true` in `--json`, "matched by
  name" in the diagram, `≈` in the doc table. Check which action it is
  before trusting what it writes.

## Flags

```
-h, --help      Print this usage information.
    --routes    Diagram the whole app: every screen and the navigation between them, instead of one page.
    --md        Export every diagram to docs/flows/ as markdown.
    --check     With --md: verify the export is up to date instead of writing it. Exits 1 when it is not (for CI).
    --json      Emit the raw flow model as JSON (the VSCode viewer consumes it).
    --doc       Print the page as the markdown document --md would export — the diagram in readable pieces when the page is large, and the interaction table (the VSCode viewer shows it).
    --root      Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
