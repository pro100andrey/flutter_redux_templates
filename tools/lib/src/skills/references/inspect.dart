/// The commands that answer a question: `check`, `doctor`, `graph`, `flow`.
const inspectReference = '''
# Asking the project: check, doctor, graph, flow

## `frx check` and `frx doctor`

Both find what the Dart analyzer cannot know: wiring drift, ungenerated code,
misplaced declarations. The analyzer knows Dart; neither substitutes for the
other. `frx check <file>` is about the files named, silent when their wiring is
whole and quick enough to run after every edit. `frx doctor` is about the
project.

`frx doctor --fix` repairs what is safe to repair: it runs codegen, regenerates
`docs/flows` and this skill, and removes a slice's folder only when `AppState`
composes it neither by field name nor by type and it holds nothing but
build_runner output. A folder holding a state file `AppState` does not compose is
a warning with no fix — wire it back, or `frx remove <x> --kind substate`, which
previews. Placement findings never auto-fix: a deliberately placed file is the
false positive being accepted.

An orphaned `build_runner watch`, one that regenerates nothing any more, is a
finding too.

## `frx graph`

- `--focus` takes a node id, a symbol or a bare name; `-d inbound` answers "what
  breaks if I touch this" and is unbounded by default.
- **Ask about a field, not a slice.** `frx graph --focus session.token -d inbound`
  keeps only what touches that field — the setters writing it, the selectors and
  reducers reading it, and the persistor, which restores all of it — where
  `--focus substate:session` on a slice with fifty fields returns the whole app.
  A `reads` edge is drawn for a direct `state.session.token` in a reducer or a
  connector as much as for a selector, so a selector listed with no reader found,
  beside a reducer reading the same field, says nothing about the field.
- The `unresolved` section matters as much as the edges: a missing edge and a
  relation that does not exist look identical, so the gaps are named rather than
  dropped.
- **"No use found" is not "unused".** The graph reads text, not types, and on a
  real project 28 of the 29 names on that list were live. Shapes it misses: an
  action held in a variable or passed as an argument, a named constructor
  (`SaveAction.draft(…)`), a base class only its subclasses name, a connector
  picked in a `switch`, a getter read by its short name inside its own type or
  through `?.`, an action dispatched at boot. Never remove a name because it is
  listed: search for it across the project first, and let the analyzer confirm
  the removal.
- **Every action class is a node**, including a private step declared beside the
  action that dispatches it. Its id is qualified by the file's main action —
  `action:setup.InstallSkillsAction._AgentWorking` — because two files in one
  slice may each declare a `_Started`; `--focus` on the bare name answers with
  both ids.

## `frx flow`

- `--md` writes `docs/flows/`; `frx flow --md --check` verifies it is current and
  exits 1 when not. Never hand-edit that folder. A project without it has not
  asked for it, and nothing creates it by itself.
- An action matched by class name alone — no import said which file — is a guess,
  and marked as one: `"inferred": true` in `--json`, "matched by name" in the
  diagram, `≈` in the doc table. Check which action it is before trusting what it
  writes.
''';
