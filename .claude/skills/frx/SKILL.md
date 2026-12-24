---
name: frx
description: >-
  Creates, renames, removes and checks every artifact of this Flutter
  AsyncRedux app together with its wiring: state slice, field, selector,
  action, page, route, tabs, navigation, connector, widget, model, enum,
  service, API client, theme values. Use before writing, changing or deleting
  any of them, after editing one by hand, and before filling in a reducer, a
  connector, a view-model or a widget, which are written differently here than
  in stock Flutter and async_redux. Do NOT hand-write these files — run the
  `frx` command.
---

# `frx`: every artifact of this architecture

One command creates an artifact and wires it. Written by hand, the file is there
and the wiring is not: the `initial()` entry, the selector getter, the route, the
auth guard.

Find the row and run the command; `frx help <command>` has its flags. The last
column holds what the help does not say: open it before you write the body.

The project's own `CLAUDE.md` or `AGENTS.md` wins over anything here. These texts
describe the template the project was made from, and it may have moved on.

| You need | Run | More |
| --- | --- | --- |
| A new slice of state: a table of things, a search, or one value | `frx add-substate <name>` | [state](references/state.md) |
| One more field on a slice that exists, with its getter | `frx add-field <substate> <name:type>` | [state](references/state.md) |
| A value computed from state: a count, a filtered list, a flag | `frx add-selector <substate> <name>` | [state](references/state.md) |
| Something that changes state: a setter, a mutation, an async operation | `frx add-action <name> --state <substate>` | [action](references/action.md) |
| Which action mixins imply or exclude which, before a second `--mixin` | `frx list-mixins` | [action](references/action.md) |
| A new screen, its connector and the route to it | `frx add-page <name>` | [screen](references/screen.md) |
| Several screens under one tab bar | `frx add-tabs <name> --tab <t1> --tab <t2> …` | [screen](references/screen.md) |
| A tap on one screen that opens another | `frx add-nav <from> <to>` | [screen](references/screen.md) |
| A widget that exists, connected to the store | `frx add-connector <name>` | [screen](references/screen.md) |
| A reusable piece of UI: an input, a button, a tile, a container | `frx add-widget <name> --dir <folder> [-k <kind>]` | [widget](references/widget.md) |
| Where widgets already live, before naming a folder for a new one | `frx list-widget-dirs` | [widget](references/widget.md) |
| Colours, sizes or spacing read off the theme | `frx add-theme-extension <name>` |  |
| A data shape the app passes around, or a union of several cases | `frx add-model <name> [--serializable] [-c <case> …]` | [model](references/model.md) |
| A fixed set of values: a status, a priority, a mode | `frx add-enum <name> -v <value> [-v <value> …]` | [model](references/model.md) |
| A service, and what lets it reach the store | `frx add-service <name>` |  |
| An HTTP API client | `frx add-retrofit <name>` |  |
| Another name for a slice or a screen, everywhere it is used | `frx rename <old> <new> [--kind substate\|page] --apply` | [remove](references/remove.md) |
| Any artifact gone, with what registers it — never `rm` | `frx remove <name> [--kind <kind>] --apply` | [remove](references/remove.md) |
| What a class, a route or a field belongs to | `frx which <identifier>` |  |
| What happens on a tap, and how the screens connect | `frx flow <page> [--doc] \| frx flow --routes \| --md` | [inspect](references/inspect.md) |
| Who reads or changes this, and what breaks if it is touched | `frx graph [--json] [--focus <artifact>] [--direction inbound]` | [inspect](references/inspect.md) |
| Whether a file just edited by hand is still wired | `frx check <file>…` | [inspect](references/inspect.md) |
| Whether the whole project is, before calling something done | `frx doctor` | [inspect](references/inspect.md) |

Names take any casing — `myProfile`, `my_profile` and `my-profile` are one
artifact — and the suffix is optional: `home` and `HomePage` are one page, and so
with `…Connector`, `…Action` and `…Service`. Pass the name as you have it.

## Before you write a body

- A reducer, a connector or a state class:
  [async-redux](references/async-redux.md). In five places this template does
  the opposite of what async_redux's documentation shows.
- A widget, a `_Vm`, a `fromStore`, a list of anything:
  [widget](references/widget.md). A view-model that compares wrong does not
  crash; it redraws everything, or shows a moment that has passed.

Two rules hold in every one of them:

- **Read through the facade, write through nested `copyWith`.** `login.email`, not
  `state.login.email`, in a reducer and in a connector's `_Factory` alike; the
  graph can only see the read that way. `state.copyWith.login(email: value)`.
- **`ui` is data-driven and knows no domain.** A widget draws what it is handed;
  the connector is where a domain value becomes a primitive, a finished string or
  a `ui`-local render model.

## What a write promises

- **All of it or nothing.** A non-zero exit means nothing was written: `64` is a
  usage error, `70` is "cannot do this here". `dart format`, the `docs/flows`
  refresh and `build_runner` run after the write and roll nothing back, so a `-b`
  build that fails is the one non-zero exit over files that did land, and says
  so.
- **`rename` and `remove` print the plan** and write nothing
  until `--apply`. Every other command that writes does so at
  once, and `--dry-run` shows the plan instead.
- `--json` prints the changeset as data; its `warnings` are what the report marks
  ⚠.
- **Several artifacts are several commands**, a prerequisite first: the slice, then
  the action on it; both pages, then the hop between them. Join them with `&&`: a
  chain that stops at the fifth leaves four wired and whole. Pass `-b` to the last
  one that writes in a package, and build a package after those it depends on.
- Beside a running `build_runner watch` a command hands the build over instead of
  starting a second one, and says so.

## By hand

- **A state file is yours to edit**: a comment, an order, a default, a member of
  the class. Only a *field* is one fact in two files, and the hook that runs after
  a write names the command that completes it.
- **After a hand edit, `frx check <file>`** — silent when the wiring is whole, and
  quick enough for every edit. Before calling something done, `frx doctor` and
  then `dart analyze`: the one knows this architecture, the other knows Dart.
- **Delete with `frx remove`, never `rm`**, which leaves the rest of the set behind
  and a package that does not compile.
- **When a feature compiles, `frx graph`** lists what it found no use of. That is a
  place to look and never a list to delete: it reads text, not types, and names
  live code too.
- `docs/flows/` is generated. Regenerate it, do not edit it.

`.frxrc` at the root holds the project's defaults, and an explicit flag always
wins. Its `"frx"` pins the version: when `frx doctor` opens with another one
running, get that version instead of regenerating what it wrote.
