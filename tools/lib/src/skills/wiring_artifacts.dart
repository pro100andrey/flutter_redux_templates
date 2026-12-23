/// The router that sits over the command skills: which `frx` command wires the
/// artifact about to be written, and the rules that belong to no single one.
///
/// Authored, like `asyncReduxSkill` and `dataDrivenWidgetsSkill`: the command
/// skills say how one artifact is written, and this is what none of them can
/// carry — what a write promises, what deletion means here, and where the body
/// of a reducer is explained.
const wiringArtifactsSkill = '''
---
name: wiring-artifacts
description: >-
  Router for this Flutter AsyncRedux + auto_route monorepo — picks which `frx`
  command wires the artifact you are about to write, and carries the rules that
  belong to no single command. Use when several artifacts are needed at once,
  when it is unclear which command owns a change, right after hand-editing files
  of this architecture, or before deleting anything — reaching for `rm` on a file
  of this architecture is the signal.
---

# Wiring artifacts of this architecture

Every artifact this architecture has is created and wired by one `frx` command,
and each command carries its own skill — how the artifact is written here, and
what its help does not say. Those skills reach you on their own: they fire on
the situation, and the file-editing ones fire again on the file. Reading them
ahead of time is not how they work and not how they are counted.

`frx --help` lists the commands. This file carries what belongs to no single one.

Names take any casing — `myProfile`, `my_profile`, `MyProfile` and `my-profile`
all resolve to the same artifact.

## More than one artifact at once

One command per artifact, a prerequisite before what needs it: the state slice,
then the action on it; both pages, then the hop between them. Each command is
its own transaction, so a chain that stops at the fifth leaves the first four
wired and whole — join them with `&&`, fix the fifth and go on from there.
Pass `-b` to the last one that writes in a package, not to each of them, and
build a package after the ones it depends on.

## The rules that belong to no single command

- **A write applies completely or not at all.** A failed write is
  indistinguishable from a write never attempted, so a zero exit means the whole
  changeset landed and you never have to parse anything to find out. Exit `64` is
  a usage error, `70` is "cannot do this here". What sits outside the
  transaction: `dart format`, the `docs/flows` refresh and `build_runner` run
  after it and roll nothing back — a `-b` build that fails exits non-zero over
  a changeset that did land, and says so.
- **After editing files by hand, run the audit, then the type analyzer.** The
  audit knows this architecture and the analyzer knows Dart; neither substitutes
  for the other. The way this one is lost is not skipping it but spacing it — run
  it once before starting and once when done and the whole middle went
  unmeasured, every finding surfacing where any of a hundred edits could have
  caused it. For one file there is `frx check <file>`: silent when its wiring is
  whole, and quick enough to run after every edit.
- **A state file is yours to edit.** A comment, an order, a default, a member of
  the class — nothing refuses it. A *field* is the exception in one respect: it
  and its getter in `selectors.dart` are one fact in two files, `add-field` and
  `remove --kind field` write both, and half of it is reported by the hook that
  runs after a write, with the command that completes it.
- **When a feature compiles, ask the graph what it left unused.** The audit and
  the analyzer both pass on a selector no reader calls and an action no widget
  dispatches. `frx graph` lists what it found no use of — a place to look, never
  a list to delete: it reads text, not types, and names live code too.
- **Deletion goes through `frx remove`, not `rm`.** It knows a substate, a page,
  an action, a model or enum, a widget, a connector and a service, and it deletes
  the *set*: a service's dispatcher, a model's `.freezed.dart` and `.g.dart`,
  a substate's whole folder. That set is the whole point — `rm` takes the
  file you name and leaves the rest, and the generated halves it leaves stop the
  package compiling on a file you never wrote. What `remove` does not do is
  rewrite the code that used the artifact: it names each file it leaves not
  compiling, as a warning in the plan, and the audit still follows. A theme extension
  and a retrofit client have no kind yet; those two are still `rm` plus the audit.
  A **field** of a substate is `frx remove <field> --kind field --state <slice>`,
  and it is the one deletion `rm` cannot even attempt: the field is a line inside
  a file that stays, and taken out by hand it leaves what was wired to it.
  A slice made with the default kind arrives carrying `value` — this is how it
  leaves, with its `Select…` getter and its setter action.
- **Around a live `build_runner watch`, commands stand down.** They hand the
  build over rather than starting a second one. The fact is reported in the
  command's own result (`--json` carries it as `build.handedToWatch`), not by the
  audit — read it there, at the moment you act. An *orphaned* watch is the
  converse: it regenerates nothing, and the audit reports it.
- **A reducer reads through the facade and writes through nested `copyWith`.**
  `login.email`, not `state.login.email` — the getters come from the `Selectors`
  mixin, on the `Action` base and on a connector's `_Factory` alike, and the
  graph can only see the read that way. The write is `state.copyWith.login(email:
  value)`, freezed's nested form.
- **`ui` is data-driven and knows no domain.** A widget draws what it is handed;
  the connector is the seam where a domain value becomes a primitive, a formatted
  string or a `ui`-local render model. A component with its own lifecycle earns a
  file in a family folder, which is what gives it a name anything else can
  reach — inside a page it has none, and the next screen that needs it copies
  it. **How a widget is fed — the render model, where it lives, and what goes in
  its equality — is `data-driven-widgets`.** That skill fires on the situation;
  it is the one to have read before writing a widget or a `fromStore`, because a
  view-model that compares wrong does not crash, it redraws everything or shows
  a moment that has passed.

## Writing the body, not just the file

A command scaffolds the file and its wiring. How the body is written afterwards
is this architecture's own, and in several places it is the opposite of what
async_redux's documentation shows — `@freezed` rather than a hand-written
`copy()`, an `extension type` facade rather than memoised selector functions,
`extends Action` rather than `extends ReduxAction`.

Read **`asyncredux-in-this-template`** before filling in a reducer, a connector
or a state class, and whenever recalled async_redux knowledge is about to be
applied here. Each command's own skill carries the rules for its artifact.

## Project defaults

A `.frxrc` at the repo root sets the house style once — `buildRunner`, `format`,
`substateKind`, and a `placement` block that silences an audit rule by id. An
explicit flag always wins. `"frx"` pins the version the project is kept with:
when `frx doctor` opens with another one running, get that version rather than
regenerating what it wrote.

## Orientation

- [`README.md`](../../../README.md) — the architecture and the full command map.
- `frx --help` — the authority, and it always travels with the CLI.
- `docs/flows/` is **generated** from the sources. Regenerate it, never hand-edit
  it; the audit reports it as drift when it falls behind.
''';
