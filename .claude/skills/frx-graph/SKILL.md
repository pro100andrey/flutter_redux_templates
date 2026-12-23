---
name: frx-graph
description: >-
  What reaches what — who can change this slice, what breaks if it is
  touched, and which selectors or actions frx found no use of. Answered by
  `frx graph` (alias `g`).
---

# `frx graph`

Emit the whole app as one graph (nodes, edges, and what frx could not resolve).

```
frx graph [--json] [--focus <artifact>] [--direction inbound]
```

## Before you run it

- `--focus` takes a node id, a symbol or a bare name; `-d inbound` answers
  "what breaks if I touch this" and is unbounded by default.
- The `unresolved` section matters as much as the edges: a missing edge and
  a relation that does not exist look identical, so the gaps are named
  rather than dropped.
- **"No use found" is not "unused".** The graph reads text, not types, and
  on a real project 28 of the 29 names on that list were live. Shapes it
  misses: an action held in a variable or passed as an argument, a named
  constructor (`SaveAction.draft(…)`), a base class only its subclasses
  name, a connector picked in a `switch`, a getter read by its short name
  inside its own type or through `?.`, an action dispatched at boot. Never
  remove a name because it is listed: search for it across the project
  first, and let the analyzer confirm the removal.
- **Every action class is a node**, including a private step declared
  beside the action that dispatches it. Its id is qualified by the file's
  main action — `action:setup.InstallSkillsAction._AgentWorking` — because
  two files in one substate may each declare a `_Started`; `--focus` on the
  bare name answers with both ids.
- **Ask about a field, not a slice.** `--focus session.token -d inbound`
  keeps only what touches that field — the setters writing it, the
  selectors and reducers reading it, and the persistor, which restores all
  of it — where `--focus substate:session` on a slice with fifty fields
  returns the whole app. A `reads` edge is drawn for a direct
  `state.session.token` in a reducer or a connector as much as for a
  selector, so a selector listed with no reader found, beside a reducer
  reading the same field, says nothing about the field.

## Flags

```
-h, --help                    Print this usage information.
    --json                    Emit the graph as JSON (the machine-readable form).
    --focus                   Only the subgraph around one artifact. Takes a node id (page:logIn), a symbol (LogInRoute, SetEmailAction), a bare name (log_in), or one field of a substate (session.token) — what touches that field, not the whole slice.
-d, --direction               With --focus: which way to follow the edges.

          [inbound]           What depends on it — "what breaks if I touch this". Unbounded unless --depth says otherwise.
          [outbound]          What it reaches.
          [both] (default)    Everything around it (the default).

    --depth                   With --focus: how many hops out to follow, or `all` for as far as the edges go.
                              (defaults to "1")
    --fail-on-orphans         Exit 1 when the "no use found" list is not empty. It can name live code — frx reads text, not types — so gate on it only where the list is known to be empty.
    --root                    Repo root to search from.
```

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
