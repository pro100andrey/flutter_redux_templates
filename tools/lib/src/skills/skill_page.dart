import 'package:args/command_runner.dart';

import '../scaffold/package_kind.dart';
import 'command_row.dart';
import 'references.dart';

/// Renders `SKILL.md`: the description that is in every session, the table that
/// says which command to run, and the rules no single command carries.
///
/// [commands] are the ones that get a row, in table order; [missing] is what
/// the project was made without, which the `add-package` row names.
///
/// **No `paths:` in the frontmatter.** It reads like a second way to trigger a
/// skill and is the opposite: the harness leaves such a skill out of the list
/// until a matching file has been opened. Five of the skills this one replaced
/// carried it, `add-field` — the command used most — among them, so exactly
/// those five were missing from the list an agent chooses from.
String renderSkillPage(
  Iterable<(Command<int>, CommandRow)> commands, {
  required Set<PackageKind> missing,
}) =>
    '''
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
${[for (final (command, row) in commands) _line(command, row, missing)].join('\n')}

Names take any casing — `myProfile`, `my_profile` and `my-profile` are one
artifact — and the suffix is optional: `home` and `HomePage` are one page, and so
with `…Connector`, `…Action` and `…Service`. Pass the name as you have it.

## Before you write a body

- A reducer, a connector or a state class:
  [async-redux](${Reference.asyncRedux.path}). In five places this template does
  the opposite of what async_redux's documentation shows.
- A widget, a `_Vm`, a `fromStore`, a list of anything:
  [widget](${Reference.widget.path}). A view-model that compares wrong does not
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
- ${_preview(commands)}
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
''';

String _line(Command<int> command, CommandRow row, Set<PackageKind> missing) {
  // A command with no arguments of its own prints args' placeholder; a `|`
  // would end the cell.
  final run = command.invocation
      .replaceFirst(' [arguments]', '')
      .replaceAll('|', r'\|');
  // In the order the packages are declared, whatever order they came in: the
  // audit compares this text, and `create` was given them as they were typed.
  final toAdd = [
    for (final kind in PackageKind.values)
      if (missing.contains(kind)) '`${kind.dir}`',
  ];
  final need = command.name == 'add-package'
      ? '${row.need}: ${toAdd.join(', ')}'
      : row.need;
  final more = switch (row.more) {
    final more? => '[${more.name}](${more.path})',
    null => '',
  };
  return '| $need | `$run` | $more |';
}

/// Which commands show their plan first, read off the flags they declare: a
/// sentence written out here would go on naming `--apply` after it is gone.
String _preview(Iterable<(Command<int>, CommandRow)> commands) {
  final planFirst = [
    for (final (command, _) in commands)
      if (command.argParser.options['apply'] case final flag? when !flag.hide)
        '`${command.name}`',
  ];
  return planFirst.isEmpty
      ? '**A command that writes does so at once**, and `--dry-run` shows the\n'
            '  plan instead.'
      : '**${planFirst.join(' and ')} print the plan** and write nothing\n'
            '  until `--apply`. Every other command that writes does so at\n'
            '  once, and `--dry-run` shows the plan instead.';
}
