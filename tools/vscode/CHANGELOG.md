# Changelog

The Marketplace renders this as the extension's **Changelog** tab.

The extension and the `frx` CLI share a version and are built on one tag — the
editor reads the CLI's contract out of generated constants, so a version pair
that can drift will. Entries here therefore cover both halves, and CLI-only
changes are marked as such.

## Unreleased

### Fixed

- **Logging in and out changes the page again.** In a project made by
  `frx create` the auth guard hung on its first redirect: after a log-in the
  log-in page stayed open, after a log-out the home page did. An existing
  project needs the change by hand: the end of `_AuthGuard.onNavigation` in
  `app/lib/navigation/app_router.dart`. *(template)*

- **Words follow the language.** A label a connector chose in `fromStore` stayed
  one switch behind, and a widget nothing else rebuilt kept the old language.
  `app/lib/language.dart` loads the words before the connectors ask for them,
  and the widgets take theirs from `S.of(context)`. *(template)*

- **`frx doctor` no longer calls a working `build_runner watch` abandoned.** One
  that an agent or `nohup` runs in the background outlives its launcher and goes
  on generating as long as it has somewhere to print. `doctor` said it
  regenerates nothing, and `-b` built over it, which stopped it. *(CLI)*

## 0.5.1

### Fixed

- **`create --without http_client,models` no longer makes a project that
  `frx doctor` warns about.** The agent skill listed the missing packages in the
  order they were typed, and `doctor` expected the order frx declares them in.
  `add-package` also left the skill alone in such a project. A project made this
  way with 0.5.0 is put right by `frx update-skills`. *(CLI)*

- **`frx … | head` runs to its end.** A reader that closed the pipe ended frx
  with a stack trace, and a command that writes with half of its work done:
  `add-page` left its files unformatted and out of `docs/flows`. Now the work is
  finished and the exit code is the command's own. Output lost to anything else,
  a full disk for one, is an error with exit code 70. *(CLI)*

## 0.5.0

### Added

- **`add-connector` fills the connector in.** It reads the widget's constructor
  and writes the fields of the `_Vm`, `equals:` and what the builder passes on,
  with the imports their types need. A callback is not compared, only whether an
  optional one is there. What is left is a `TODO` per field in `fromStore`:
  where the value comes from. *(CLI)*

- **A callback is recognised by a name of the project's own.** With
  `typedef OnPick = void Function(String)`, `frx doctor` no longer reports an
  `OnPick` as a field left out of `equals:`. *(CLI)*

- **A widget folder can be inside another.** `add-widget --dir reader/composites`
  was refused. `list-widget-dirs` and the editor's picker list such folders, and
  `add-connector` and `remove` find the widgets in them. *(CLI and extension)*

### Changed

- **One agent skill instead of twenty-six.** `.claude/skills/frx/` holds a table
  of what somebody needs and which command gives it, and a text per artifact
  beside it. The skills it replaces were never opened, and their descriptions
  cost every session about 6 KB; this one costs about 0.6 KB. Commands that write
  into a package the project was made without are left out of the table, and
  `add-package` brings them in. `frx update-skills` removes the old skills by
  `.frx-owned` and leaves every other one alone. *(CLI)*

## 0.4.0

### Added

- **`--doc` on `add-field` and `add-selector`.** It says what the thing is, and
  the text is written as a `///` comment above the field and above its getter.
  *(CLI)*

- **`doctor` compares the state with the facade.** A field typed into a state
  file by hand had no getter, compiled, and passed every check. It is now a
  warning naming the `add-selector` that completes it; a getter reading a field
  that is gone is an error. `field-without-getter` in `.frxrc` turns the first
  off. *(CLI)*

- **`doctor` finds an async reducer that returns a stale state.** With no
  `await` on the way to the `return`, or with one inside
  `state.copyWith(x: await …)`, whatever another action wrote meanwhile is put
  back, and nothing reports it. `stale-reducer-state` turns it off. *(CLI)*

- **`frx check <file>…`.** Whether the wiring of those files is whole: silent
  and `0` when it is, the findings and `1` when it is not, in about a tenth of a
  second. *(CLI)*

- **An FRX panel, with an icon of its own.** *App* is what the Explorer's tree
  was, easier to read: a field and its selector are one row that says who reads
  it, actions go by their short names, and a screen opens onto where it leads
  and what it dispatches. *Health* says what `doctor` found, whether the watch
  runs, and whether a change generates code; the number of problems is on the
  icon. Rename and remove moved to the right button. *(Extension)*

- **A row of the panel opens the Map on itself,** standing on that slice or
  screen. *(Extension)*

- **The Map finds things.** A search over screens, slices, actions and fields:
  `Ctrl+F` or `/` in it. *(Extension)*

### Changed

- **The Map shows one thing and what it touches.** It opened on every line in the
  app at once. Now one slice or screen is in the middle, what reads or reaches it
  on the left, what it changes or opens on the right, and a click on a neighbour
  goes there. The whole app is behind **All**. Names wrap and are never cut.
  *(Extension)*

- **The navigation map and Flow are tabs of the Map.** They were diagrams in a
  markdown preview, small and with nothing to click; **Open as a diagram** still
  draws them there. Their buttons on every markdown preview are gone.
  *(Extension)*

- **A rename or a removal is shown as the editor's own diffs,** with its files in
  the FRX panel, grouped by what happens to them. It was a table of whole paths in
  a markdown preview. **Apply** and **Discard** are words now, not ✓ and ✕.
  *(Extension)*

- **Adding an action is one window.** Its name and Enter: the kind used last is
  first, the slice is the one whose row, lens or open file it was asked from, and
  another slice or the mixins are a row away. It was up to four windows. **Add
  Substate** and **Add Page** are one instead of two. *(Extension)*

- **`build_runner` is asked about once in a project,** not at every change:
  Always, Never, or Just This Once. The answer is changed under *Health*, and
  `frx.runBuildRunner` still overrules it. *(Extension)*

- **`Ctrl+Alt+F` is the editor's again.** It opened the FRX menu, and took *find
  in list* away from every list in the window. The menu is in the palette and on
  the status bar. *(Extension)*

- **`remove` and `rename` no longer take `--force`.** It was a retired spelling
  of `--apply`, kept out of `--help`; it is an unknown option now, exit `64`.
  *(CLI)*

- **The extension starts only in a frx project.** It was activated in every
  window, loaded all its modules and searched three levels of folders. In a
  folder without `app/lib/navigation/app_router.dart` nothing of it runs until
  one of its commands is called. *(Extension)*

- **A leftover `build_runner watch` is stopped only while the watch toggle is
  on.** One started in a terminal was stopped with it off, too. *(Extension)*

- **An unchanged graph redraws nothing.** Every save rebuilt the tree and laid
  the map out again; when the CLI answers what it answered before, neither
  moves. *(Extension)*

- **The extension needs the CLI it ships with.** The fallbacks for older ones —
  a Flow page without `--doc`, warnings read off stderr — are gone.
  *(Extension)*

- **A new project is on Dart 3.14 and async_redux 30.** With `material_ui` in
  place of the deprecated `package:flutter/material.dart`, and equatable,
  fast_immutable_collections, file_picker and window_manager at their current
  majors. The platform folders are what Flutter 3.50 creates: iOS 15 and
  macOS 12 at the least, Gradle 9.5, Kotlin 2.4. It needs that Flutter; on
  Linux, `libx11-dev` and `libxi-dev` to build. *(Repository)*

- **`graph` and `flow --routes` take half the work, `doctor` two thirds.** Each
  file is read once and a barrel walked once, however many ask. On an app of
  770 files `graph` went from 5.3 to 2.9 billion instructions, with the same
  output to the byte. *(CLI)*

- **`frx create` decides everything before it writes.** `--without` used to
  write the whole project, then edit and delete the part left out. It takes a
  third of the work, and nothing is on disk when it refuses. *(CLI)*

- **A state file can be edited by hand.** The agent hook of a new project
  refused every edit to one, a comment included, and read shell commands with
  regular expressions to catch the rest. `check-wiring.sh` replaces it: it runs
  after the write, asks `frx check` about the result, and speaks only when a
  field and its getter have come apart. An existing project keeps its old hook;
  the README says what to replace. *(Repository)*

- **No more `/// Returns email` over `get email`.** Every getter frx wrote
  carried a line repeating its name, and replacing or deleting it was a fifth
  of the hand edits one project made to its facade. Without `--doc` there is no
  comment; `add-substate` and the template's own facade lost theirs too.
  *(CLI, Repository)*

- **`dart format` stays out of lines a command did not write.** The whole file
  was formatted, so in one with a layout of its own two new fields came with
  seven changed lines nobody asked for. A file that was formatted still comes
  out formatted. *(CLI)*

### Removed

Each with what does the same:

- **`frx watch`.** The editor's **Watch**, or
  `dart run build_runner watch --workspace` from the repo root. *(CLI)*

- **`frx list-substates` and `frx list-routes`.** `frx graph` names both, and
  `frx graph --json` carries every field they printed. *(CLI)*

- **`frx new`.** A dialogue over the `add-*` commands, which stay, as does
  `frx create`. The editor asks the same questions. *(CLI)*

- **`frx batch`.** Run the `add-*` commands one after another, joined with `&&`.
  Each is all or nothing on its own; nothing takes back the ones before. *(CLI)*

- **`frx completions`.** The installer no longer touches the profile for it. The
  two lines it added there, under `# frx completions`, are harmless and can be
  deleted, and so can `~/.config/fish/completions/frx.fish`. *(CLI)*

- **The daily question whether a newer `frx` exists.** `frx upgrade --check`
  answers it, and the editor still says when the CLI and the extension are not
  the pair that shipped together. *(Extension)*

### Fixed

- **A new page, connector, widget or theme extension imports the Material
  library its package declares.** In a project on `material_ui` each one opened
  with the deprecated import. *(CLI)*

- **A class that takes its fields in the header is read.** Dart 3.13's
  `class _Vm({required final int id})` was not a view-model to the equality
  check, nor a source of route parameters, and `add-nav` refused it. *(CLI)*

- **F2 and the lenses act on the project the file is in.** With several projects
  in one window they acted on the selected one; F2 outside any project is now
  Dart's own rename. *(Extension)*

- **What frx inserts is laid out like its neighbours.** With `--no-format`
  three `add-field` in a row put three fields on one line and their getters in
  one block. A new element now gets a line, an indentation and a comma like
  the ones beside it, and a new getter the blank line they have. An insertion
  no longer lands between an element and the comment about it. *(CLI)*

- **`remove` takes the blank line along.** A removed getter left two blank
  lines, or one above the `}`; and a comment at the end of a removed line
  stayed behind to describe the next. *(CLI)*

- **`add-field --force` keeps the field's comment.** Retyping a field deleted
  the `///` lines above it. *(CLI)*

- **A build is no longer handed to a watch that has just stopped.** A
  `build_runner watch` that exited while frx was looking at it counted as this
  repository's, and the build was skipped. Linux only. *(CLI)*

## 0.4.0

### Fixed

- **`graph` no longer reports a field read through a getter as unread.**
  `state.session.hasToken` — a getter on the state class, or an extension on
  it — was recorded as a read of a field called `hasToken`, which the slice
  does not have, so the `token` behind it was listed `written, nothing reads
  it` and `--fail-on-orphans` failed on a live field. The frx-graph skill
  sends an agent to `frx remove` whatever that list names. A read of a name
  that is not a field now counts as a read of the whole slice, as a getter
  returning the slice already did. *(CLI)*

- **A release carries its own version in the skills it writes.** `xtask
  version` bumped the three declarations and left the `.claude/skills/.frx-owned`
  stamp and the template that packed it at the version before, with no test
  failing — v0.3.0 and v0.3.1 each shipped that way, so `frx create` wrote
  projects that `update-skills` then called out of date. The skills are no
  longer packed: `frx create` writes them from the running binary, so a new
  project's skills are always the ones its frx would write, and a bump no
  longer rewrites the half-megabyte template for a one-line stamp. The verb
  writes the declarations, renames the CHANGELOG's `## Unreleased` to the
  version and regenerates the stamp; it refuses before writing anything when
  the version has a `+build` (npm strips it) or there are no notes to name.
  The skills freshness test compares the stamp too. *(CLI, Repository)*

- **The release runs the CLI's test suite before it publishes.** Its `cli`
  job compiled and smoke-tested, and the release did not wait for CI — v0.3.6
  and v0.3.7 were both public before CI on their commit reported — so a stale
  embedded template could ship in every binary. A `tools` job now runs CI's
  `ci-tools` gate, and the release needs it. *(Repository)*

- **`graph` keeps live code off the "nothing reaches" list.** That list is
  what an agent is told to `frx remove`, and it named live code in ordinary
  shapes. `--focus` recomputed it on the subgraph, so every dispatcher outside
  the focus vanished — `--focus substate:login` called the three login actions
  dead on this very template; it is now always the whole app's verdict,
  filtered to what the focus shows. Dispatches the graph now follows:
  `dispatchAll([…])` and `dispatchAndWaitAll([…])` element by element, both
  arms of `x ? A() : B()`, a local holding the action, `widget.store.dispatch`
  and `this.dispatch`, an action imported through a barrel, and a dispatch in
  an action file's top-level function; one it cannot trace is listed under
  `unresolved` rather than dropped. Reads it now counts: selector methods
  (`todos.byIndex(0)`), `this.<composite>`, a selector held in a local, and a
  field read through an `AppState`-typed parameter or local. A connector built
  by a named constructor, a tear-off (`X.new`) or an extension method, or
  declared second in its file, counts as built; a slice named with a
  one-letter word (`eCommerce`) keeps its selectors; and an action's writes
  are all of them, not the first `copyWith` it meets. *(CLI)*

- **`rename <substate>` renames the substate, not every word spelling it.**
  `rename theme appearance` rewrote `ui/lib/theme/*` imports, `MaterialApp(
  theme:)`, widget locals and generated files — 87 analyzer errors — and
  `rename connectivity network` moved the imports of a service folder it did
  not move. It rewrites an import only when the file it names moves, a field
  only where it names the `AppState` slot, and it now reaches `test/`.
  *(CLI)*

- **A name that would break the project is refused before anything is
  written.** Reserved words (`add-substate class` threw a stack trace),
  members a field or parameter would clash with (`copyWith`, `hashCode`, a
  page's `key`), enum values `values`/`index`/`name`, and a widget named after
  a class its own template uses (`Text`), in every scaffolder. `add-substate`
  refuses Redux's shared folders — `add-substate common --force` deleted
  `redux/common/action.dart` — an `AppState` field that is not a substate
  (`wait`) and a name whose classes exist (`app`). `create` refuses a name
  that is a template package, a dependency, or a Dart or Java keyword.
  *(CLI)*

- **`remove` leaves nothing behind that it does not name.** A tab page leaves
  the router's nested `children:` and its shell's `routes:` and bottom bar
  together (a shell that would keep one tab is left for its author, and
  named); every kind's preview lists the files still importing or naming what
  it deletes, `add-nav` hops included; and `doctor` reports an import of a
  project file that does not exist, which is what those left behind
  otherwise looked like after it said ✓. *(CLI)*

- **Smaller CLI fixes.** `doctor` and the flow docs find a route's connector
  in a subfolder through the router's import; `add-field … 'table:IMap<K, V>'
  --force` retypes the scaffolded `Add<X>Action` too; an edit keeps a CRLF
  file's line endings under `--no-format`; `.frxrc` defaults go before a
  `--` rather than after it, where they read as names. *(CLI)*

- **The extension acts on the project you are in, and says why it refuses.**
  "Overwrite?" is offered only for a real collision — a missing package or
  an unknown substate used to ask it too, and retry with `--force`. Commands
  use the edited file's project, else the tree's, so a multi-root workspace
  whose project is not the first folder works. The tree, watch, audit and
  code lenses move together when folders change. A `build_runner watch` that
  fails to start says so instead of spinning forever; two quick starts spawn
  one watch. The Map reports a failed `frx graph` instead of drawing an empty
  app, and closing it mid-load no longer throws. On Windows, `dart` is found
  on a Flutter-only install and a `frx.path` pointing at a `.bat` runs.
  Refreshes run one at a time and ignore generated files. Typed names are
  trimmed, and one starting with `-` is refused. *(extension)*

- **Projects made by `frx create` keep their data to themselves and start
  anyway.** Settings and the session token live in the app's own support
  directory, not a shared `~/Documents/settings.db` on Linux and Windows. One
  unreadable saved value (a theme index out of range) falls back to its
  default instead of stopping the app on every launch. A log-out is saved at
  once, and pending state when the app is hidden. The HTTP logger no longer
  fails a JSON-array or plain-text response, and hides `Authorization`,
  cookies, passwords and tokens. Release Android and every macOS build may
  reach the network; `--wasm` web builds start; and a Linux desktop without
  NetworkManager (WSL, containers) starts, assuming it is online.
  *(template)*

- **The installers.** `install.sh` refuses a musl system (Alpine) instead of
  installing a glibc binary that fails with `not found`; writes bash's PATH
  line where bash reads it (`.bash_profile` on macOS, never a new
  `.bash_profile` that hides `.profile` on Linux); and makes `--dir`
  absolute. `frx completions zsh` no longer prints `command not found:
  compdef` in every new shell without `compinit`. `install.ps1` under
  `irm | iex` leaves nothing in your session, keeps `%USERPROFILE%`-style
  PATH entries unexpanded, and downloads without PowerShell 5.1's progress
  bar. CI now runs `install.sh` end to end against a synthetic release under
  sh, dash, bash and busybox ash, and `install.ps1` under `iex`; the release
  runs the template's gate as well as the CLI's before it publishes.
  *(CLI, Repository)*

- **`.frxrc` applies inside `batch` and `new`, and `"buildRunner": false` no
  longer stops every codegen command.** The false default injected
  `--no-build-runner`, a negation `--build-runner` did not have then, so every
  command that runs codegen exited 64 in a repo that said it; a false default
  for a flag with no negation now writes nothing, and `--build-runner` has
  its negation now, which a false default writes. The defaults were applied
  only to the command line you typed, and `batch` and `new` hand the commands
  they build back to the runner, so a batch ignored `substateKind` and the
  wizard's commands ignored every key. They apply to every command now, and
  the wizard stops asking whether to run build_runner when `.frxrc` has
  turned it on. *(CLI)*

- **`batch` takes the short names, and fails when its build does.** A
  declaration is the commands you would have typed, and `as` or `ap` was
  refused as "not a creation command" — `rm` too, for the wrong reason. An
  intent may name its command by any short name the shell takes, and is
  judged and reported by the command's name. A batch whose codegen failed
  exited 0; it now exits with the failed build's code, as a single command
  does, and the written change stays applied. *(CLI)*

- **`frx new` builds lines its commands accept.** A model's "With
  fromJson/toJson?" became `--json` — machine output, on `add-model` — rather
  than `--serializable`, and a widget went without the `--dir` that
  `add-widget` requires. The menu's descriptions, every `--kind` menu
  (default first) and whether to ask about build_runner are read off the
  target command's own parser, and the widget entry asks its kind and then a
  folder, offering the ones in use and the kind's usual home. *(CLI)*

- **`add-action --state` and `create --org` refuse what the project cannot
  hold.** `add-action -s common` (or `models`, `services`) passed because the
  folder existed, and wrote a reducer into shared code; `--state` is now held
  to the test `add-field` uses — a folder with a state file is a slice — and
  the refusal lists the slices there are. `--org` was not checked at all:
  `--org com.new` wrote `package com.new.…` into `MainActivity.kt`, and
  `--org my-co` an application id Android refuses. Each segment must now be
  letters and digits, starting with a letter (Android refuses `-`, Apple
  `_`), and no Java or Kotlin keyword — so `--org in.co.acme` is refused as
  well, because `package in.co.acme…` does not compile in Kotlin. The project
  name is checked against Kotlin's hard keywords (`fun`, `val`, `when` …)
  too. *(CLI)*

- **A name is spelled the same in every file that carries it.** `add-widget
  x_axis_label` wrote `xaxis_label.dart` (and `step_2_form` wrote
  `step2_form.dart`), because the file name was parsed back out of the
  Pascal-case class, and `remove` then called it `XaxisLabel`; class and file
  are now two renderings of one list of words, as `add-model` already had
  them. `add-tabs -t BasketPage` registered `BasketRoute` while its shell
  listed `BasketPageRoute()`, a class nothing generates. `add-service
  sync_service_service` took `Service` off the paths twice and off the
  classes once, writing `sync/sync.dart` beside a dispatcher importing
  `sync_service.dart`. *(CLI)*

- **`add-connector` imports and builds the widget `add-widget` wrote, or
  refuses.** It imported `package:ui/widgets/<name>.dart`, a folder
  `add-widget` no longer writes into, and built `const <Name>()`, while every
  widget kind takes a required argument — so the pairing the README
  recommends never compiled. It now finds the widget's real file and class,
  leaves a TODO where the arguments go, and refuses when no widget, or more
  than one, answers to the name. *(CLI)*

- **Every command finds a page's connector where the router does.**
  `remove`, `rename`, `list-routes`, `flow` and `add-nav` looked only at the
  flat path `add-page` writes, while `doctor` and the route map follow the
  router's import. A connector moved into `connectors/auth/` compiled and
  passed `doctor`, and then `remove` left a dangling import of it, `flow`
  refused a page `flow --routes` draws, and `list-routes` handed the editor a
  path to nothing. All five follow the import now, and `add-nav` writes its
  imports relative to where the connector is. *(CLI)*

- **`add-nav` refuses a hop it cannot wire whole.** `--via` was checked as an
  identifier only, so `--via class`, `--via required` and `--via key` each
  scaffolded a page that does not compile; it now passes the gate every other
  written name does. A connector that builds its page in a form the lookup
  does not match — `ui.CatalogPage(...)`, a tear-off — had the argument
  skipped while the page still gained `required this.<callback>`, so the
  connector stopped compiling and the command reported success; the hop is
  now refused, naming the connector. *(CLI)*

- **`flow` and `graph` take a dispatch to mean one action.** The page walk
  looked a dispatch up by its import alone and, when the class there was not
  action-shaped, fell back to the file's main action, so the diagram showed
  another action's writes and mixins under the dispatched name. The graph
  resolved each page step against whichever region the walk met first, so two
  regions dispatching same-named actions both drew their edge to one
  substate's. Both now resolve by one rule, each step against the file that
  holds it. `dispatch(a.SaveAction())` through an import prefix read as a
  class called `a`, leaving the action dispatched by nobody and on the orphan
  list; a dispatched call result (`_build()`, `widget.make()`) was dropped
  without a word and is now listed under `unresolved`. And `flow` resolved
  `package:<pkg>/` by folder name, so a business package renamed in its
  pubspec pointed every import at nothing and drew each action as one that
  writes nothing; it reads the workspace's package map. *(CLI)*

- **An edit keeps the file it splices into valid.** Retyping `points` from
  `int` to `double` turned `/// Returns points` into `/// Returns podoubles`:
  a doc line is now retyped only at its `[Type]` reference, and a map of
  `int` to `int` no longer has one reference replaced twice (`[Stringk]`).
  Retyping a table to `IMap<Id<Task>, Task>` left its `Add` action on
  `Object` placeholders. A file with no imports took its first above a
  `library;` directive, which then does not parse, and the router's first
  connector import put Flutter's package import below the relative ones. A
  file that does not parse is refused before it is edited, naming its first
  syntax error, where some edits spliced into a tree recovered from the
  broken source. Two edits over one range stop the command instead of
  corrupting the file silently — the check's first catch: a change-log entry
  and a stale label beside it on one line, removed together, took the list's
  `]`. Under `--no-format` a member added to an empty `{}` gets a line of its
  own. *(CLI)*

- **`doctor --fix` leaves a running watch to build, and unwires an orphan the
  way `remove` does.** The repair ran `dart run build_runner build` itself,
  past the check every writing command makes, and a second build_runner asks
  a running one to exit — so the command reached for when something looks
  stale stopped the watch about to regenerate it. It hands the build to a
  live watch now, as a writing command does. Its orphan repair rebuilt half of
  `remove`'s unwiring and left the orphan's line in `store.dart`'s change log,
  naming a field `AppState` no longer has; it calls the unwiring `remove`
  uses. *(CLI)*

- **`remove` names what is left behind once, and only what is.** A field, a
  selector and an action's waiting getter each ran a text search of their own
  and printed a second block: `.isWaiting` matched `.isWaitingForType`, a
  field's scan saw only its own slice's actions, and a connector that
  dispatched an action and read its getter was listed twice. One search now
  finds the members a removal takes off a substate as whole tokens reached
  through its slot (`logIn.tags`, `copyWith.logIn(tags: …)`), so a widget's
  own value of the same name is not the slice's. `remove --kind selector`
  previewed with "Dry run — nothing written." to someone who had asked for no
  dry run; it says "re-run with --apply", like every other removal. *(CLI)*

- **`rename` reaches every package that can see what it renames.** Its sweep
  walked `business`, `app` and `ui`, so a file anywhere else — a storage file
  importing a renamed state — kept naming the old one. It sweeps the
  non-generated files under `lib` and `test` of the packages that declare the
  artifact and of every package that depends on one of them. *(CLI)*

- **A move onto a file, or of one that is gone, is refused before anything
  is written.** A move replaced its destination without a word, and a move
  whose source was missing threw halfway through an apply; only `rename`'s
  own pre-flight guarded either. Every command now refuses both — a missing
  source whatever the flags, an existing destination unless the command's
  `--force` means overwrite. The collision guard read `--force` by name, so
  `add-field`'s retype and `remove`'s hidden apply counted as "overwrite",
  and a refusal suggested `--force` to commands where it is not the remedy;
  the hint is printed only where it is. *(CLI)*

- **Completion offers what each argument is.** It was keyed on the command's
  name, so `add-action <name>` was offered substates for a name it is about
  to write, as were the second arguments of `add-selector` and `add-field`,
  while `add-nav`, `flow` and `add-package` were offered nothing. A substate
  now completes to substates, a from, to or page to routes, `add-package`'s
  kind to the package kinds, a looked-up name to any artifact, and a new name
  to nothing; options and their values are skipped when counting, and `-s` is
  read as `--state`. *(CLI)*

- **On Windows, every `dart` the CLI starts is found, and one that will not
  start is said, not thrown.** Five places started a bare `dart`; a
  Flutter-only install puts `dart.bat` on PATH, which cannot be started
  directly, so the error escaped after the tree was written — a stack trace
  and exit 255 over a write that succeeded. frx resolves `dart.exe` the way
  the extension does, falls back to the shim through `cmd.exe`, and splits
  `dart format`'s file list to fit the command line Windows allows. A format
  that cannot start is a warning, a build or watch a refusal, a failed `dart
  fix` a warning with its output. Off Windows the launch is unchanged.
  *(CLI)*

- **`frx watch` stops once, and on Windows takes build_runner with it.** A
  stop interrupts build_runner's process group, which frx is in, and frx
  counted that echo as a Ctrl-C: one SIGTERM and one real Ctrl-C, or two
  SIGTERMs, sent build_runner the second SIGINT it treats as a hard exit. A
  stop now runs once. On Windows the stop ended the launcher and left the
  build script under it running; it takes the whole tree (`taskkill /T`).
  *(CLI)*

- **`frx upgrade` swaps in only a binary it made runnable and checked against
  its own checksum.** `chmod`'s exit code went unread, so a staged copy it
  failed on could be renamed over a working frx, leaving a binary on PATH
  that cannot run. The checksum line was found by how it ends, which takes
  `old-<asset>`'s digest for the asset's; the file-name column is compared
  whole now, `*` binary-mode marker allowed, as both installers do. *(CLI)*

- **`install.ps1 -NoModifyPath` suggests a PATH change that adds rather than
  replaces.** It printed `setx PATH "<dir>;%PATH%"`: pasted into PowerShell,
  `%PATH%` stays literal and the user PATH loses every other entry; pasted
  into cmd, the machine PATH is copied into the user's and `setx` truncates
  it at 1024 characters. The hint is now what the installer does itself, by
  hand: read the user value unexpanded, write it back as `REG_EXPAND_SZ`,
  broadcast the change. *(CLI)*

- **The agent skills say what the commands now do.** `frx-add-action` told an
  agent in its context that several mixins end the `after()` chain, and in
  its trap that none has since async_redux 28.3.1; the trap is right and is
  now the only statement, and the action template's comment on mixin order
  agrees. `frx-add-connector` says the widget must exist first and that the
  call it builds waits on a TODO; `frx-add-package`'s table is rendered from
  the package kinds rather than retyped; `frx-rename` lists the flags it now
  shares with every writing command. *(CLI)*

- **More small CLI fixes.** `rename x HomePage` refused over the registered
  `HomeRoute` but named `HomePageRoute`; it names the route it checked.
  `add-substate` no longer refuses a name whose `<Name>Waiting` class exists
  — no substate kind writes that enum. `frx add-model` with no name, outside
  a project, exits 64 for the missing name rather than 70 for the missing
  monorepo. `list-substates --help` describes `--root` as every other command
  does. *(CLI)*

- **The extension decides build_runner once, before the command runs, and
  the CLI builds.** Five policies disagreed: the scaffolders ran build_runner
  themselves, in a package guessed from a path read out of the human report;
  `add-field` passed `-b` in ask mode without asking; rename read ask as
  never; and remove asked after the plan. The answer now comes before the run
  — from the watch, `frx.runBuildRunner`, and whether the command takes `-b`
  — and rides on it as `-b` or `--no-build-runner`, rename and remove
  included. Every writing
  command runs with `--json`, the file opened afterwards comes off the
  change's absolute paths, and a build that fails after the write is reported
  as that, not as a command that did nothing. *(Extension)*

- **A read that never answers is stopped.** A refresh asked for while one
  runs waits for it, and a read had no deadline — so one hung `frx graph`
  held every later refresh for the rest of the session, and closing the
  session killed nothing. `graph`, `doctor`, `which`, `flow` and the upgrade
  check now stop after 120 s, or when their session closes; writes have no
  deadline, since `-b` builds inside the command. *(Extension)*

- **Each command acts on its own project.** With two projects open, "Doctor —
  fix" resolved through the active editor's project, so it could repair one
  and re-audit the other; it uses the audit's own root. The Map resolved the
  project and frx its own way, with an error that had no Install or Settings
  button; it asks as every other command does. File events in `/x/app2` were
  taken for `/x/app` by string prefix. *(Extension)*

- **Smaller extension fixes.** On Windows the upgrade check asked the `dart
  run` fallback `upgrade --check` — it knew the fallback only as a bare
  `dart`, and Windows resolves an absolute `dart.exe` or `dart.bat` — and
  could offer an Upgrade with nothing installed to replace; it keys on where
  the binary came from. A theme extension's `.g.theme.dart` and flutter_gen's
  `.gen.dart` each set off a refresh; the extension reads the CLI's full list
  of generated suffixes. Adding a navigation hop in an app with no pages said
  there was nothing to diagram; it says what it cannot do. *(Extension)*

- **`doctor --root` names files the same way from anywhere.** Some checks
  named a file relative to the repository and others relative to the working
  directory, so a finding read `../../app/lib/...` or `app/lib/...` depending
  on where doctor was started. Every message now names files from the
  repository root, and the extension tells "issues found" from "could not
  audit" by the CLI's own `EXIT.found` rather than by guessing at the code.
  *(CLI + extension)*

- **`upgrade --check` exits 1 only when an update is available.** A failed
  or refused upgrade exited 1 too, so a script gating on `--check` could not
  tell "there is a newer frx" from "could not find out". A failure or a
  refusal now exits 70 and prints `✗ …`, as every other command's refusal
  does. *(CLI)*

- **`doctor --fix` removes only a folder nothing composes and nobody wrote
  in.** The repair ran the whole substate unwiring on any folder the audit
  called an orphan, and the audit called folders orphans it had not proved
  dead: an emptied folder `AppState` still composed lost its live field, its
  `initial()` entry, its change-log line and its facade, and an uncomposed
  folder holding a state file and actions was deleted whole, without a
  preview. A folder is now an orphan only when `AppState` reaches it neither
  by field name nor by state type and it holds nothing but build_runner
  output — the audit and the repair ask the same test, and the repair asks it
  again before deleting. A folder with a state file is a warning naming the
  way out (wire it back, or `frx remove <x> --kind substate`), with no fix.
  Each remedy runs on its own, so one refusal no longer skips the rest and the
  re-check; a part whose build went to a live watch re-checks as pending, a
  warning, rather than failing the run; and a build `--fix` could not run says
  why. *(CLI)*

- **`remove`, `rename` and `add-nav` act on the files the project wires,
  wherever they moved.** With a page and its connector moved into `auth/`,
  `add-nav` wired the connector half of a hop into a page it never edited and
  reported success, `remove` left `auth/home_page.dart` behind, and `rename`
  left it declaring the new class under the old name: the page is now the
  file its connector imports, and a connector that builds a page frx cannot
  find is refused. The router-import fallback took the first file with the
  connector's basename, so `remove settings --kind page` deleted an admin
  folder's `settings_page_connector.dart`; the file has to declare the
  connector's class. A page registered twice — at the top level, then as a
  tab — kept its nested route and its shell's tab; every registration and
  every shell's tab goes. A `package:business/` import of a removed state
  outlived the folder. And in a project nested inside another, both commands
  located `AppState` again by walking up, so `remove --kind substate --apply`
  edited the outer project; they read the workspace `--root` resolved, and a
  forced `rename --kind` with no source is refused rather than exiting 255.
  *(CLI)*

- **`rename` rewrites only the packages that can see what it renames.** The
  sweep ran its heuristics in all seven packages: renaming `home` rewrote an
  `http_client` endpoint `'/home'`, renamed an `http_client` DTO whose
  generated half kept the old name, and rewrote a `models` field read that
  `models` cannot mean. It now covers the packages declaring the artifact and
  every package whose pubspec depends on one of them, and parses a file only
  when its text holds a word a rule needs. *(CLI)*

- **`add-connector` builds the class the widget file declares, and a path
  picks one of several.** The class was the file name in Pascal case, so the
  template's `auth_from_container.dart`, which declares `AuthFormContainer`,
  got a connector calling `AuthFromContainer(`, and `add-connector
  AuthFormContainer` found nothing. The class is read off the file, and a
  widget is found by its class or its file name in any casing. A name several
  widgets answer to exits 64 listing `frx add-connector <folder>/<file>` for
  each, and that path names the widget outright. *(CLI)*

- **A setter's payload is `value`, and a slice cannot take a name an action
  member has.** Every action mixes in a getter per slice, and a setter named
  its payload after its field, so `add-field login 'language:String?'
  --action` beside the template's `language` slice, and `add-substate query
  -k search`, wrote invalid overrides — and `add-substate value` broke every
  setter in the template. Setters take `value`, as every one in the template
  already did, and `add-substate` refuses `value`, the public members of
  async_redux's `ReduxAction` and `VmFactory`, and any public member a
  project action declares, naming whose it is. `add-substate updated -k
  table` wrote a local read before its declaration. *(CLI)*

- **`flow` and `graph` follow an app-package action, and a name on disk that
  is not one no longer takes them down.** An action the page reached through
  an import outside `redux/<slice>/actions/` — the kind that dispatches a
  `GoAction` — became a bare name: its writes, its cascade and the hop it
  makes left the flow, the route map and the graph, with exit 0. It is read
  where the import names it. A match by class name alone was drawn as read;
  it is marked — `"inferred": true` in `flow --json`, "matched by name" in the
  diagram, `≈` in the doc table — and the hop such an action makes is an
  inferred edge on the map and in the graph. A `_shared/` or `2fa/` folder, a
  private-only `_steps.dart`, `next ?? const HomeRoute()` or
  `nav.LogInRoute()` each threw, and since every flow read builds the same
  index, one of them took down `flow`, `flow --routes`, `flow --md`, `graph`
  and doctor's docs check. A pubspec's quoted `name: "business"` left every
  `package:business/` import unresolved, and a root-level package re-exporting
  actions was not followed. *(CLI)*

- **`flow` and `graph` tell apart what shares a name.** Two `SetEmailAction`s
  imported under the prefixes `login` and `reg` both resolved to the second,
  so the log-in field was drawn writing `registration.email`; a step keeps its
  prefix and is looked up through it. A sign-up region's `SetEmailAction`
  reused the log-in region's reading in the diagram, the doc table and the
  route map; a spelling that means another action in another region gets a
  key of its own, `SetEmailAction (SignupRegion)`. `panel.PanelConnector()`
  through a prefix was not counted as built, `new SetTokenAction.clear()` was
  read as a class called `clear`, a dot shorthand's `.search()` was followed
  into the factory's own `search()`, and a `|` inside a dispatch split the
  doc table's row. *(CLI)*

- **A doc-comment directive the analyzer warns about no longer blocks
  editing.** An unpaired `{@template}` or an unknown `{@inheritDoc}` is
  reported at warning severity, and counted as a parse error: every editor
  refused the file (exit 70) and doctor and graph listed it as not parsing.
  Only a syntax error makes a file not parse now. *(CLI)*

- **An edit writes code that compiles, whatever shape the file has.** An
  import of the right file under `show IList` counted as importing `ISet`; a
  `show` now grows, a `hide` lets go, and a prefixed import gets a plain one
  beside it. An appended import moved a line's trailing `// ignore:` onto
  itself, removing the first import deleted the library doc, and a file with
  no imports took one above its `#!` line or licence. A field added after a
  positional parameter with no comma wrote `(int id{String? note})`, removing
  a positional one took the named group instead, and an empty `AppState()`
  got its field as a positional parameter. A table retyped to `IMap<Id<Task>,
  Task>` left `Id` unimported in its `Add` action, and a value type holding a
  record's comma was split in two; `add-selector --type Task?` wrote no
  import for a project model. *(CLI)*

- **A build that fails after the write is reported with the write.** When
  `dart` could not start after the changeset applied, the build threw: no
  `--json` object, exit 70 over empty stdout — the editor said "FRX failed"
  over a write that had happened — `batch` lost its combined report, and
  `doctor --fix` abandoned the repairs after it. The report is printed
  whatever the build did, its `build` gains `failed` and `error`, stderr says
  the files are written and the build is what did not happen, with the
  command to run, and the exit is build_runner's code, or 70 when `dart`
  could not start. The extension reads a non-zero exit over an applied
  changeset as a failed build rather than one that was not needed. *(CLI +
  extension)*

- **What a command warns about reaches `--json`, and the editor shows it.**
  `add-page --public`'s "could not find _authArea" and `add-field`'s "already
  present — skipped" were narration, which `--json` skips — and the editor
  runs every write with `--json`: a public page stayed behind the guard under
  a "created page" toast, and a field already there reported success. So did
  `remove`'s list of files it leaves not compiling, in the plan the editor
  shows. Every writing command's `--json` carries a `warnings` array, printed
  as `⚠` lines in the human report; the extension writes them to the FRX
  channel with a notification, lists them in a rename or removal plan, and
  counts them after the apply, whose changeset no longer lands in the channel.
  *(CLI + extension)*

- **`--no-build-runner` says no on the command line, whatever `.frxrc` says.**
  The flag had no negation, so `.frxrc`'s `"buildRunner": true` put a build
  into every run the editor started, its `never` and **Skip** included, and
  nothing on a command line could take it back. It is negatable on every
  writing command and on `batch`; an explicit choice beats `.frxrc` both
  ways; and the extension passes `-b` or `--no-build-runner` to every command
  that can build. *(CLI + extension)*

- **A preview refuses what the run would refuse.** The collision guard was
  skipped in preview, so a rename onto a file already there previewed as a
  plain move (exit 0) that `--apply` refused with no remedy. A human preview
  shows the plan with the blocked change marked `✗` and refuses as the run
  would, a `--json` preview refuses with nothing on stdout, and a command with
  no `--force` says "Move it away or remove it first." The guard also runs
  before anything is read, so an overwrite target that is not UTF-8 is refused
  (70) or, with `--force`, overwritten, where both crashed with exit 255. Every
  `--diff` names its files from the repo root: `rename` run from `tools/`
  wrote `a/../business/…`, which `git apply` rejects. *(CLI)*

- **`batch` builds every package it wrote, dependencies first, and says how
  each went.** Its builds went in intent order and stopped at the first
  failure without a word about what they skipped — a failing `app` left
  `business` unbuilt and `cart_state.freezed.dart` missing. Packages build in
  pubspec dependency order, every one runs, the human report ends with a line
  per package, and the exit is the first failure's code. An unwind that could
  not restore a file was contradicted by "Dry run — nothing kept." and exit 0;
  it lists what is still in the tree and exits 70. An intent asking for help
  printed usage into the `--json` stream and counted as success; it is
  refused. `{"public": false}` became `--no-public`, which args rejects,
  making the whole batch a usage error; `false` for a flag with no negation
  now means the flag left off. And `.frxrc` was read from the first `--root`
  while the command used the last. *(CLI)*

- **`remove` names every file it leaves not compiling, and only those.** The
  search for readers of what goes missed `SelectSession(state).isAvailable`, a
  field read through a local in the slice's own actions, the accessors a
  getter takes with it (a table's `byId`) and members named like `source` or
  `on`; it invented readers in `copyWith.logIn(email:)`, which writes a field
  a selector removal keeps, in `authApi.logIn(email:)`, and in a file
  importing a surviving class of the removed one's name. Removing one slice's
  `LoadAction` took another slice's `isWaiting` getter. `--state
  forgotPassword` missed `forgot_password/`, "not found" named
  `archive_task_action_action.dart`, graph's own `selector:SelectTheme.darkish`
  was refused as a facade called `selector:SelectTheme`, and a bare `_cache`
  exited 255. An ambiguous name exits 64 with the reason as its last line and
  no usage text, which the editor had shown instead of it ("Run \"frx help\" to
  see global options."). *(CLI + extension)*

- **Pages, tabs and enums refuse what would compile and then break.**
  `add-tabs main -t main -t settings` made the shell its own tab and nested
  `MainRoute` in itself, clean to the analyzer and to doctor; a tab named like
  the shell, or twice, is refused. `-p user_id:int -p userId:String` gave the
  page one field twice, and `-p vm` was shadowed by the connector builder's
  `vm`; both are refused. `add-enum` wrote into a `models/` that was not a
  package in a project created without it; it refuses as `add-model` does,
  naming `frx add-package models`. *(CLI)*

- **A second Ctrl-C always ends `frx watch`.** A stop ignored every Ctrl-C,
  trusting a timeout that holds only as far as `kill` can be started, so on a
  minimal image a wedged watch left frx unkillable from the keyboard. The
  second press kills the watch and exits 130, during a stop as before one,
  and a `SIGTERM` after a Ctrl-C no longer sends build_runner the second
  `SIGINT` it treats as a hard exit mid-drain. *(CLI)*

- **Smaller CLI fixes, from the same review.** `add-nav home HomePage` wired
  a page to itself and a second `add-nav` under the other spelling added a
  second callback; names are compared as pages, and a callback parameter no
  longer shadows `dispatch`. `add-action -k waiting` said a slice was unwired
  whenever its getter could not be added; it quotes the real refusal. `frx
  new` passed `-k` for an accepted default, overruling `.frxrc`'s
  `substateKind`, and accepted folders `add-widget` refuses. `doctor` names
  an unregistered connector by its real path. A refused
  `upgrade` is marked `✗`. On Windows, a project path holding `&` no longer
  runs a stray command through the `dart.bat` fallback. *(CLI)*

- **The build question is a dialog, and its answer reaches the CLI.** In ask
  mode the write waited on a notification that Do Not Disturb or a busy
  corner hides — nothing happened and no progress showed; it is a modal
  question, and Cancel cancels the command. An out-of-enum
  `frx.runBuildRunner` threw from every build-capable command; it reads as
  `ask`. The session's watch was consulted rather than the target project's,
  so a write into a second project skipped its build, and a command with no
  build step said "Watch will regenerate the code". *(Extension)*

- **The Map and the pickers recover from a failed graph read, and the Map
  redraws in place.** A failed read was kept as the session's answer, so a
  window opened before the CLI was installed, or with a wrong `frx.path`,
  gave the Map and every picker nothing for good; the next ask reads again,
  and a `frx.path` change refreshes. The session watched only the state, the
  router and the connectors, so an edit to the persistor or a page drew the
  old graph; it watches every package `lib/` the graph reads. An open Map
  stayed bound to a closed session when the project changed, reported a slow
  failed read behind a newer one or after it was closed, and reloaded on
  every save, losing its scroll and open lists; it follows the session, and
  draws a changed picture into the page it has. *(Extension)*

- **A tree row, F2 and the plan act on what they name.** Remove, Rename and
  Add Action on a tree row resolved their project from the active editor, so
  with a file of another project open, Remove on this project's `home` ran
  against the other; a row's actions act on the row's project. F2 kept a
  failed `frx which` as "not ours" until the document changed; it asks again.
  A plan that could not be written was a silent No, and dragging the plan tab
  to another group counted as closing it; the first says why, the second
  still waits. On Windows a stopped or timed-out run killed only `cmd.exe`
  and left `frx` running behind a `.bat` shim; it is stopped as a tree. Two
  **Upgrade** clicks no longer start two upgrades of one binary.
  *(Extension)*

### Changed

- **`graph` no longer says "nothing reaches" a name.** It reads source text and
  not types, so a use in a shape it does not follow is one it does not see: on a
  real project 28 of the 29 names it listed were live, and the frx-graph skill
  sent an agent to `frx remove` them. The section is now "no use found", asks for
  a search before a removal, and its reasons say what was looked for (`no reader
  found`, `no construction found`). The skill lists the shapes it misses and no
  longer advises removing. The tree's marks read the same way, `--json` keeps its
  keys, and `--fail-on-orphans` still fails on a list that is not empty.
  *(CLI, Extension)*

- **Note for 0.3.7: `graph --fail-on-orphans` gates on more than it did.**
  0.3.7 added fields nothing reads and service dispatchers nothing constructs
  to the orphan list, and the flag fails on every entry of it — so a CI step
  that passed on 0.3.6 can fail on 0.3.7 with no change to the project. The
  0.3.7 notes filed both under *Added* without saying so. Each entry names
  what to remove; `frx graph` without the flag prints the same list and
  exits 0. *(CLI)*

- **`rename` is a writing command like the rest.** It declared by hand the
  flags the others share, with help that had drifted, and did its own plan,
  diff, preview, apply and codegen. It goes through the same write path now:
  its refusals come before anything is written and read `✗ …` like every
  other command's, the human plan lists the edited files as well as the
  moves, and `--help` reads as `remove`'s does. The `--json` result is
  unchanged. *(CLI)*

- **A command reports itself by its name, and refuses in one voice.** A
  writing command's `--json` result carried the spelling typed, so `frx aa …
  --json` said `"command": "aa"`; it is the command's name now, whatever
  alias ran it. `flow` and `graph` printed their refusals as `frx: …`, while
  one from a reader they did not wrap came out `✗ …`; every refusal is `✗ …`,
  exit code 70 as before. *(CLI)*

- **`graph` stops re-reading what it has read.** The route map built a flow
  reader of its own inside the graph's read, and each barrel and action file
  an import named was re-read on every lookup: on the template a graph read
  goes from 735 file reads to 402, 31 action-file reads to 16, and three
  readings of `AppState` to one. The orphan list is computed once, with the
  graph — a `--json --fail-on-orphans` run computed it four times — `flow
  <page> --doc` reads that page's flow rather than the whole route map, and a
  writing command's plan parses each file once. *(CLI)*

- **The extension reads `frx graph` once per change, for everything that
  draws it.** The FRX tree read it on every change, the Map again on every
  open and ↻, and the pickers spawned `list-substates` and `list-routes`,
  whose rows the graph carries whole. The session holds one read, refreshed
  at each change, and the tree, the open Map and the pickers draw from it; a
  command aimed at another project reads that one afresh. One F2 asks `frx
  which` once, where preparing the rename and making it each asked.
  *(Extension)*

- **The settings say what they do now.** `frx.path` names every place
  auto-resolution looks — PATH, `dart install`'s directory, the installer's
  `~/.frx/bin`, then `dart run` — and `frx.runBuildRunner` covers every
  writing command, decided before the run and passed as `-b` or
  `--no-build-runner`. The extension's README follows. *(Extension)*

- **`tools/lib/src` imports only downward, and a test holds it.** One import
  cycle ran through thirteen of its directories; they now form an order, and
  `layering_test` fails on an import that points sideways or up, or a
  directory with no layer. It admits no exception: the last one, the engine
  refreshing `docs/flows`, is now handed in by the commands. *(Repository)*

- **The CLI's command tests run in-process.** Seventy-odd tests spawned a
  process per CLI call, most of the writing ones a `dart format` on top; they
  call the runner now, and the suites that assert on what a splice wrote take
  an unformatted fixture — `remove_kinds` 22.6 s to 3.0 s, `retype_field`
  16.6 s to 4.4 s, `doctor` 13.1 s to 2.3 s. Subprocesses remain where they
  are the point. Fixtures and scratch trees clean up after themselves, two
  `add_selector` tests that passed on the fixture's own getter add one, and
  the extension's tests put back what they stub. *(Repository)*

- **`code_builder` and `dart_style` are no longer dependencies.** The
  substate scaffold was the one built from `code_builder` objects and run
  through the formatter; it is string templates like every other, sharing
  their field setter and freezed header, and what it writes is identical
  after `dart format`. *(Repository)*

- **The extension's contract with the CLI carries more.** Node and edge
  kinds, change operations, generated-file suffixes and the commands that
  take `-b` are generated from the CLI, so a new kind stops the Map page
  compiling rather than falling to a default branch; the layout paths the
  extension watches and names come from the same constants, and a guard scans
  all of `src/` for hand-spelled ones. *(Repository)*

- **Working on frx has its own page.** Building from a checkout, the task
  runner, the architecture and the test tiers moved from the README to
  `tools/CONTRIBUTING.md`; the README is what frx does for someone using it,
  and describes the fixes above as they behave. Its graph schema had drifted
  — "seven kinds of edge" over a table of eight, no field kind — and
  `readme_graph_schema_test` now fails when it names a kind the graph does
  not have, or leaves one out. Exit codes are named once, and the README
  lists every check that exits 1. *(Repository)*

- **A writing command's `--json` carries `warnings`, and its `build` carries
  `failed` and `error`.** Both are additions, as the format promises: the
  array is always present, empty when there is nothing to say, and the two
  build fields read `false` and `null` in a plan, like the other event
  fields. A consumer that ignores what it does not recognise sees no change;
  one that reads them learns what the human report says with `⚠` and `✗`.
  *(CLI)*

- **A run of capitals ends before the capital that starts a word.** Names
  were split only after a lower-case letter or a digit, so the Pascal
  spelling of a one-letter word fused with the next: `XAxisRoute` read back
  as `xaxis`. `HTTPServer`, `QAndA` and `IList` now split the standard way,
  so `add-widget HTTPServer` writes `http_server.dart` where it wrote
  `httpserver.dart`. Names without such a run keep their words, and the
  template's artifacts, routes, graph and flow docs derive what they did.
  *(CLI)*

- **The command skills say what each command's own flags do.** Every skill
  ended on one sentence — every writing command takes `--dry-run`, `--json`
  and `--force`, and a non-zero exit means none of it landed — which gave
  `remove` a `--dry-run`, `add-nav` and `batch` a `--force`, the readers a
  write, and every command an exit rule a failed build breaks. The sentence
  is built from each command's parser, and the authored skill text follows
  this round's fixes: `add-field`'s setter example takes `value`, and
  `frx-doctor` says what `--fix` removes and what it leaves. *(CLI)*

- **Six pieces have one owner each, with no change in output.** `settle`
  orders everything after a write — format, refresh, after-steps, closing
  line, builds — for one command and for a batch alike; an action's graph id
  is spelled and read back by `NodeId` alone; `rename --kind` offers the
  kinds its enum declares; the `name:type` split is private to the parser
  that checks it; the extension's `Invocation` carries a version only on its
  installed arm; and a scaffolder test's precondition runs before its own
  tests only. *(Repository)*

### Added

- **`frx --version` names the build.** `frx 0.4.0 (678d5db, 2026-09-27)`: the
  commit the binary was compiled from and its date, `+changes` when the source
  was not committed, `unstamped build` from `dart install` or `dart run`. Two
  builds 261 commits apart both called themselves 0.3.7. *(CLI)*

- **A project can pin its frx: `"frx": "0.4.0"` in `.frxrc`.** `docs/flows/`
  and `.claude/skills/` are written the way one version words them, so two
  machines with two versions rewrote them back and forth. Under another version
  `doctor` says so first, exits 1 and does not judge those files, and a write
  leaves `docs/flows/` alone. *(CLI)*

- **`install.sh` links `frx` into `~/.local/bin`** when that is on `PATH`. The
  profile line reaches only the shells a person types in, so an agent or an
  editor started from the desktop got `frx: not found`. Another `frx` there is
  left as it is, and `--no-modify-path` makes no link. *(CLI)*

## 0.3.7

### Fixed

- **`graph` reads every action class, not every action file.** A file under
  `actions/` holds its public action and, often, what it dispatches on the
  way — a private `_ProbeStarted` beside `ProbeEmbedSpeedAction`, a
  `CloseTaskAction` beside `OpenTaskAction`, a `ReopenAndCheckAction` that
  dispatches the `ReopenAction` its file is named for. Keyed on the file, the
  graph had one node per file and reported every dispatch of the others as
  unresolved — seventeen on one project, each a class three lines under the
  import that declared it — and the main action itself as reached by nobody
  when its dispatcher was the second class in its own file. Read as one file,
  it also blended them: the last `reduce()` answered `isAsync` for all, so
  `frx flow` drew an async action as a plain arrow. Each class is now its own
  node, read on its own, resolved through the file's import or from the file
  itself; a private one is `action:<substate>.<MainAction>.<_Step>`, since two
  files in one substate may each declare a `_Started`, and carries its line.
  A named constructor (`RefreshAction.forOperator()`) and a `const`
  construction resolve to the class. *(CLI; the FRX tree and the Map title a
  private step by its file's action — `InstallSkillsAction._AgentWorking`
  where the tree said `_AgentWorking`.)*

- **A connector opened through a function is built by its callers.** A
  dialog's connector is constructed in one place — the `openSettings(context)`
  its own file declares — and the screens that open it call that. The graph
  counted constructions and reported the connector as one no file constructs,
  and with it every action only it dispatches. A file that calls a function an
  imported file declares, where that function constructs a connector, now
  builds it; `HelpConnector.show(context)` the same way. *(CLI)*

- **A gap in a region is reported against the region.** A dispatch the graph
  could not resolve inside a region connector was listed under the page's own
  file, where the line is not. *(CLI)*

- **A connector file that puts `_Factory` first is still the connector.** A
  consumer node was named by the file's first class, so the node was
  `_Factory` — three files in a project all called that, one node. It is
  named by the first public class, or the file. *(CLI)*

### Changed

- **The repository's tasks are data.** `tools/tool/xtask.dart` — a
  CommandRunner that had replaced the Makefile — is gone; the tasks are
  `xtask.yaml` at the repository root, run by
  [`package:xtask`](https://pub.dev/packages/xtask), and the nine with real
  logic in them (`version`, `dist`, `cli-verify`, `pack-template`,
  `install-ext`, `profiles`, `uninstall`, `format-workspace`,
  `codegen-drift`) are verbs in `tools/bin/xtask.dart`. `cd tools && dart
  run :xtask check` is what a person runs before calling work done — CI's
  jobs run the gate sets below, which add what needs a display or a
  toolchain `check` does not assume — `install` puts `frx` on PATH and the
  extension into `$PROFILE`, `--dry-run` says what either would do first,
  and `--list` groups every task by who runs it. The options a task took
  (`--profile`, `--code`, `--names`) go after `--` to the task that reads
  them — `ext -- --profile Flutter`, `profiles -- --names`; `install` is a
  gate set and takes none, so the environment (`PROFILE`, `CODE`) is how it
  gets them, as before. The schema beside the file
  (`xtask.schema.json`) completes it in an editor.

  CI names no command of its own any more: each job runs one gate set —
  `ci-workspace`, `ci-tools`, `ci-installers`, `ci-extension`, and in the
  release workflow `release-cli` and `release-vsix` — and what a job
  provides (the checkout, the toolchain, `flutter pub get`, `npm ci`) is
  marked as not a gate, with the reason. `xtask --check-ci` reads both
  workflows and refuses a step that names a command without one; it runs
  as the `ci-drift` task, in `check` and in CI's own `tools` job. The
  release's smoke test of the compiled binary is the `dist` task now, so a
  developer's `dist` and the release's build are one thing. *(repository)*

- **The Map's page script is TypeScript.** It was the one untyped file in the
  extension: the picture's shape was declared on the side that builds it
  (`map.ts`) and taken on trust on the side that draws it (`media/map/map.js`),
  so a field renamed in one place broke the other only where a jsdom test
  happened to look. It is `src/page/map.ts` now, compiled by
  `tsconfig.page.json` into the same `media/map/map.js` the webview loads,
  against the same `picture.d.ts` the extension reads — the webview boundary
  is a type-checked contract. The tests that grepped the script's source for
  a line of code are gone with it (they would have been reading compiler
  output); what they claimed is pinned in jsdom where a DOM can see it, and
  the placement math, which needs a layout engine, stays a browser's to
  check. `noUnusedLocals`/`noUnusedParameters` are on, and the `eslint`
  directives that referred to a linter this project never ran are gone —
  typescript-eslint does not yet support the TypeScript this builds with.

- **Dev dependencies:** `@vscode/vsce` 4, a major version — 0.3.7 is the
  first VSIX it packaged (`npx --yes @vscode/vsce` had run the locked 3.9.2);
  the file list and manifest came out as 0.3.6's but for the version; `@types/node` and `mocha` to their current patches; the
  lock's transitive advisories (`brace-expansion`, `fast-uri`, `js-yaml`,
  `qs`, `undici`) resolved — none of them ship, the extension has no
  runtime dependencies. `@types/vscode` stays at 1.120.0: the highest
  published at or under `engines.vscode`, which is where vsce requires it.

### Added

- **`graph --focus session.token` — one field, not the slice.** A slice with
  fifty fields is a hub: every selector on it reads it, every setter writes
  it, and an inbound walk from the slice was the whole app (106 of 234 nodes
  for one `console`). Focused on a field, the edges at the slice are kept
  when they name the field or the whole slice — a flat `copyWith` and the
  persistor's restore change every field — and the walk goes on from what is
  left: 26 nodes. Every `reads` edge now says which field (`via
  session.token`), a substate node lists its `fields`, and a field the state
  class does not have is refused with the ones it has. *(CLI)*

- **`graph` records a direct read of the state.** `state.console.projectId`
  in a reducer, `store.state.session` in an `onInit`, `state.memory.x` in a
  connector callback that skipped the facade — the one reference no edge
  recorded, so "what breaks if I touch `console.seq`" missed the reducer
  reading it, and a selector on the dead list sat beside a reducer reading
  the same field with no way to say *dead selector, live field*. A `reads`
  edge from the action, page or connector, by field. *(CLI)*

- **`graph` reports a service dispatcher nothing constructs**, by the rule
  the connector verdict uses: it is built once, where the app wires its
  services, and one nothing constructs is dead with every action only it
  dispatches. `builds` edges reach `service:` nodes. *(CLI)*

- **`graph` reports a field nothing reads.** The question a dead selector
  could not settle: `SelectSetup.agentErrorOn` on the list says the getter is
  unused, and whether the field behind it is depended on every reducer and
  connector reading the state directly. Now that those reads are edges, by
  field, the list says `field:setup.agentErrorOn  written, nothing reads it`
  — four actions write it, nothing looks — and stays quiet about
  `console.seq`, whose selector is dead and whose field a reducer reads. A
  field is live when anything that is not a dead selector reads it, or when
  anything live reads the whole slice; the persistor's reads do not count.
  `--fail-on-orphans` gates on it. The FRX tree lists a slice's fields under
  it, with the same mark; `--focus field:setup.agentErrorOn` is accepted as
  the list spells it.

## 0.3.6

### Fixed

- **The FRX tree has its rows when its section is opened.** The graph behind
  it was read on the first `getChildren`, and a refresh only dropped the cache
  for the next one — but VS Code asks only a section that is visible and
  expanded, and holds a hidden section's refresh until it is opened. So a
  section collapsed at startup, or collapsed while the last change landed,
  ran `frx graph` on the click that opened it, and the rows arrived a CLI run
  later — beside a Dependencies view that had them at once. A refresh now
  reads immediately, and the activation refresh reads the tree along with the
  first audit.

- **A Map column is wide enough for the names it hides.** The column was
  measured to its widest *visible* line — the titles, subtitles and counts —
  while the actions and selectors under a substate start folded, and a folded
  name has no width to measure. Expanding `boot` then ran
  `SetEmbedderRendezvousAction` out past the box's edge. The measurement now
  unfolds every list first, and lets the layout engine size the column to its
  content rather than walking the lines by a selector — which is what the
  lists were missing from.

- **The Map no longer hangs the window on a cycle of builders.** A connector
  built by one of two connectors that build each other sent the nesting walk
  round that cycle forever, on the picture's first draw, with the extension
  host — and every other extension in it — stuck behind it. The walk is now
  bounded by the column: the row keeps its builder, and the cycle is cut at
  the first of its own rows, as before.

- **The Map's columns stay where they are across a click.** The shorter
  column is placed level with what it relates to, and which column that is
  was decided on every redraw from a height the last placement had set —
  so each expand, fold or resize handed the placement to the other column
  and every row on the page moved. The height is cleared before measuring,
  and the placed column now keeps the placement until the other is shorter
  by half: a row that opens is not a picture that changed shape.

- **`remove <action>` takes a waiting action's getter with it.** The one
  thing an action's `add-*` wires is the `isWaiting` getter keyed on its
  type, and a removal deleted the file and left the getter and its import
  behind — `selectors.dart` naming a type that was gone, with a note to go
  run the audit. The facade is unwired in the same plan; a getter another
  facade member still reads is kept and named in the preview. *(CLI)*

- **`add-action -k waiting` imports the action into the facade.** The
  `isWaiting` getter it writes names the action as a type argument, and
  `selectors.dart` imports nothing that declares it; the getter was written
  and the facade stopped compiling, on the first waiting action in a fresh
  project. *(CLI)*

- **A `--json` run keeps stdout to the one object.** Every apply printed
  `✓ docs/flows refreshed` on stdout ahead of the changeset, and a build
  asked for with `-b` inherited build_runner's output there too — in a
  repository with `docs/flows/` no `--apply --json` parsed. Both go to stderr
  in a machine run, where they are still said. *(CLI)*

- **The FRX panel is there when the window is.** The extension activated on
  `onStartupFinished` alone — after every other extension, which with the
  Dart tooling was eight seconds into the window — so the panel appeared
  late with nothing to say why. It now also activates on the marker file
  the CLI keys on (`app/lib/navigation/app_router.dart`), and the manifest
  check refuses a glob that drifts from the generated marker path.

### Added

- **A large page's flow is drawn in pieces.** `frx flow --md` and the Flow
  view drew a page as one sequence diagram however many lanes it took, and
  mermaid fits the drawing to the page: a screen composed of fifteen regions
  came out at forty-five lanes with every label at three pixels. Past a dozen
  lanes a page is now one diagram per interaction, each with only the lanes
  it touches, under a heading naming it. `frx flow <page> --doc` prints that
  document for one page, and the Flow view shows it — the interaction table
  included — falling back to the bare diagram on a CLI without the flag.
  *(CLI + editor)*

- **`add-action --mixin sequential`** — async_redux 28.3.1's `Sequential`,
  a FIFO queue per key: actions run one at a time, in dispatch order. The
  catalogue carries its knobs (`sequentialKeyParams`, `discardQueueOnError`)
  and its incompatibilities (`Debounce`, `UnlimitedRetryCheckInternet`),
  which the package asserts at runtime but the analyzer does not see — so
  `add-action` refusing the pair up front is the only refusal a release
  build gets. The catalogue test now reads those pairs off the package's
  `_incompatible<A, B>` calls as well as its collision markers. *(CLI)*

- **The graph names an orphan folder's actions as a gap.** An action's
  substate is the folder it sits in, and nothing checked that `AppState`
  still composes it, so `frx graph --json` emitted actions of a substate no
  consumer could find — the Map threw on its first draw. Such an action now
  stands on its own and comes with an `orphan-substate` entry in
  `unresolved` naming the folder and the two ways out. *(CLI)*

### Changed

- **The template requires async_redux ≥ 28.4.** `business` and `app` pin
  `^28.4.0`: the mixin catalogue, the skills and the audit now describe
  28.4's behaviour — every hook chains, `Sequential` exists — and a project
  resolving an older 28.x would be told things that were not true of it.
  The template's own `WaitingAction` marks both hooks `@mustCallSuper`, as
  async_redux's are from 28.4, so an action that writes its own `after()`
  and forgets `super` hears it from the analyzer where it is written, not
  only from `doctor`. Verified on a project created from the template:
  build, analyze, tests, `doctor`, and an action scaffolded
  `-k waiting -m sequential -m nonReentrant`. *(template)*

- **No mixin frx offers ends the `after()` chain any more.** async_redux
  28.3.1 made `NonReentrant`, `Throttle` and `Fresh` chain to `super.after()`,
  and the catalogue test — which reads that off the package — said so.
  `swallowsAfter` is false for every mixin; `WaitingAction` is still emitted
  last, and the `action-mixin-order` audit still reads the flag, so both fire
  again the day a mixin stops chaining. *(CLI, with async_redux ≥ 28.3.1)*

- **The build tasks are a Dart program.** `tools/Makefile` is
  `tools/tool/xtask.dart` — `dart run tool/xtask.dart install --profile
  Flutter`, `… version 0.3.6`, `… check`, the same targets under the same
  names. The Makefile bumped versions with perl (because `sed -i` differs
  between BSD and GNU), listed VSCode profiles through python, and ran on
  neither of the platforms the CI's Windows leg exists for; the tasks are in
  the project's language now, with its `args` and its tests. `PROFILE` and
  `CODE` in the environment still stand in for the options. *(repo)*

- **The Map page has tests that run it.** `map.test.ts` pinned what the
  script says; a jsdom suite now pins what it does — the wires a picture
  yields, the focus, the pane, the folds, the gaps and what a refresh
  remembers. Two regressions that the text tests let through were caught by
  hand in a browser; these would have caught them.

- **The Map's pane reads as relations, not as lines.** Hovering `memory`
  listed fifty entries, twenty of them beginning `MemoryConnector ·`. Each
  row across is now said once, with the actions and selectors behind its
  line under it, and a trigger they all share — a page whose every dispatch
  runs through one callback — said once beside the row. The unresolved edges
  at the foot of the page are grouped the same way, by reason: seventeen
  gaps were two sentences, each repeated. Lines that change state are drawn
  over lines that only read it, so the answer to "who changes this" is never
  under a grey line in the bundle.

- **Less work on the paths that run all the time.** The code-lens provider
  compiled its five path patterns from `LAYOUT` on every edit of every Dart
  file, and searched the document's text twice for one class; the patterns are
  now built once with the root, and the text is read once, and only when a
  lens needs it.
  The Map's crossing count is an inversion count over a Fenwick tree instead
  of a comparison of every pair, the sweep no longer flattens every subtree
  or re-indexes the facing column on every pass, and it stops at the pass that
  changes nothing — the same orderings, in a sixth of the time on this
  repository's shape and a fortieth at three thousand lines. (The facing
  column is still indexed once per pass; what stopped is indexing it again
  for every subtree.) The Map page reads each row's rectangle once
  per redraw and attaches its wires in one append (it re-laid the page out
  once per line), and lights a hovered row from the adjacency it recorded
  while drawing rather than by asking the DOM for every wire. The tree
  computes what each substate owns once per read instead of once per row.
  The installed binary's `--version` is remembered while the file is the same
  one, so a refresh spawns two processes, not four. Process output is decoded
  once, and a machine read — the graph, the audit, a plan preview — logs its
  size to the channel rather than its hundred kilobytes of payload.

## 0.3.5

### Fixed

- **`frx which <name>` exits 1 when nothing is wired under that name.** It
  printed "is not a wired frx substate or page" and exited 0, which read as
  success to anything that does not parse English — an agent gating a rename on
  it, a script's `&&`. Now `grep`'s convention: 1 is "no", not "broken", and
  `--json` still prints `{kind: null}` on it. The editor's rename provider reads
  the JSON and ignores the code. *(CLI)*

- **A doctor finding about a declaration lands on its line, not on line 1.**
  Findings carried a file and nothing finer, so the Problems panel put every
  squiggle at the top of the file — a route with no connector, a duplicate
  getter, a `with` clause in the wrong order, all on line 1 of a router or a
  facade hundreds of lines long. `--json` findings now carry 1-based `line` and
  `column` when the check read a declaration (route entries, `AppState` fields,
  change-log entries, getters, mixin clauses and hooks, misplaced declarations,
  view-model fields, a NUL byte), and the extension anchors the diagnostic
  there. Findings about a whole file — a missing part, a stale export — carry
  neither, and the human report appends `path:line:column` only where there is
  one. Additive: a consumer that predates the two fields reads the shape it
  always did.

- **The stale-skills finding names the command that fits.** It said "written by
  0.3.2" and stopped, and for the case that actually happened — the tree and the
  binary both said 0.3.4 and disagreed, because one was a build between
  releases — it read as a contradiction. Three cases now, each with its remedy:
  written by an older frx (`frx update-skills`), by a newer one (`frx upgrade`,
  or `update-skills` to write them back down), or by another build of the same
  version (one side is between releases; which command depends on which side
  you are keeping). *(CLI)*

- **The template shipped seven selectors nothing read, with doctor green.**
  `frx graph` listed `canEnterApp`, `SelectSession.isAvailable`/`token` and four
  per-slice `isWaiting` getters under "nothing reaches", and nothing gated on
  that list. `canEnterApp` and the four `isWaiting` are gone — the barrier folds
  off `isBusy`, which is why they had no reader — and the auth guard and
  `run_env` now decide on `session.isAvailable` through the facade instead of
  spelling `state.session.token != null` twice, so the session selectors have
  the reader they were written for. The graph reports nothing unreached. *(template)*

- **The README command map had drifted.** `add-package` and `update-skills`
  had been on the CLI for releases and were not in the table. Both are, and
  `readme_command_map_test` now reads the table against the runner the way
  `skills_freshness_test` reads the skills. *(CLI)*

- **A command with no `frx` to run comes back at once.** When neither the
  binary nor a `dart` to `dart run` it with could be found, the "could not find
  the `frx` CLI" notification offered *Install frx* and *Open Settings*, and the
  command waited for the answer. A notification with buttons stays up until it
  gets one, so every command's promise stayed open until a click — nothing a
  person would notice, but the integration test runs `frx.doctor` on a runner
  that has neither, and timed out at 60s. The notification still offers both and
  acts on the pick; the command no longer waits on it.

- **The CLI on Windows.** The suite's first run there found three things a
  user would have met. The agent-hooks check looked for the platform separator
  in a hook command, which on Windows is `\`, so every hook read as a bare
  name and a missing script was never reported — the fail-open the check
  exists to catch. Paths built from the source constants kept the `/` the
  constant was written with and gained `\` from every join after it, and went
  into graph JSON and findings that way. And a diff header carried `\`, which
  `git apply` does not read. All three are fixed, and the suite compares paths
  as paths rather than as spellings; the Windows leg stays informational until
  a run comes back green. *(CLI)*

### Added

- **`frx graph --fail-on-orphans`** exits 1 when the "nothing reaches" list is
  not empty — a gate for CI, and the template's own CI runs it. Kept out of
  `doctor` on purpose: frx's own `add-action -k waiting` writes an `isWaiting`
  nothing reads yet, and a check that fired on the tool's own output would be
  noise. *(CLI)*

- **The extension warns when it and the CLI are not the pair that shipped
  together.** Compared by major.minor once per session on resolve; a CLI that
  is behind gets an "Upgrade frx" action that runs `frx upgrade` from the
  editor, one that is ahead is told to update the extension. The failure it
  names was quiet: an extension a minor ahead offers a `--kind` the binary
  rejects, and the user saw "FRX failed (exit 64)".

- **The extension checks for a new frx release once a day.** `frx upgrade
  --check --json` already answered the question with an exit code written for
  gating; the editor is the one surface open every day that never asked it.
  Installed binaries only, at most once per 24 hours, and never a word on
  failure — offline, endpoint down and a binary too old to know `--check` all
  look the same from here.

- **A real-VS-Code integration suite** (`npm run test:integration`, on
  `@vscode/test-electron`) — activation in the monorepo, every contributed
  command registered in the running host, `frx.doctor` end to end. The unit
  suite runs against a hand-written `vscode` stub and could not say any of
  that; CI now runs both.

- **The one-line installer wires shell completions in.** A `# frx completions`
  line in the profile it also puts `PATH` into (zsh, bash), or
  `~/.config/fish/completions/frx.fish`; `--no-modify-path` leaves both alone,
  and a re-run adds nothing twice. `frx completions` existed; nothing sourced
  it. *(CLI)*

- **The CLI suite runs on Windows in CI**, informationally for now
  (`continue-on-error` until a run comes back green), with a `.gitattributes`
  that keeps every checkout LF so the byte-comparing tests compare bytes and
  not line endings. The binary shipped for three platforms and the suite had
  only ever run on one. *(CLI)*

### Changed

- **The FRX Map's page script and styles are files, not a template string.**
  `media/map/map.js` and `map.css`, loaded by URI under the same nonce CSP; the
  picture crosses as a JSON block. Eight hundred lines of JavaScript sat inside
  a TypeScript string behind two levels of escaping that nothing checked — a
  lone `\n` in it became a real newline in the emitted script and the page
  stopped parsing, with nothing anywhere saying why. The unit suite now parses
  the script as JavaScript.

- **`frx new` reads its answers through the console**, so the wizard has tests:
  a scripted conversation in, the echoed command line and its effect out. It
  read `stdin.readLineSync()` directly and was the one command with none. *(CLI)*

- **`discover.ts`'s installer directories are kept in step by a test**, which
  reads `install.sh` and `install.ps1` for their defaults, rather than "by hand".

- **Version bumped to 0.3.5 right after the 0.3.4 tag** — see the stale-skills
  entry for what a working tree that still says 0.3.4 costs.

## 0.3.4

### Fixed

- **`graph` no longer calls a selector dead because its reader holds the facade
  in a variable.** The chain rule counted `chats.unreadTotal` when the receiver
  heads the chain — how a class mixing in `Selectors` reaches one — and refused
  any segment in front of it except the literal `select` of the spine that no
  longer exists. A file that does `final s = _Reader(state); s.chats.unreadTotal`
  was therefore read, scanned and not counted, so a selector only it reads came
  back on the list frx uses to say "you can delete this". On a real project that
  was the application's tray icon, and the one false positive left in the list.
  A receiver is now judged by *type*: a class with `Selectors` in its `with`
  clause is the facade, and so is a variable, field or parameter holding one, or
  the type where the facade is built in place. Not "any receiver" — a substate's
  field and its selector are spelled the same, so that would have read
  `state.session.token` as a selector and hidden every genuinely dead one behind
  the substate it reads. Measured on the same project: five edges gained, none
  lost. *(CLI)*

- **`remove --kind selector` takes the imports the getter was the last reason
  for.** The splice pruned only the imports a table knew about, so a getter's
  own went on standing: the action file behind
  `_state.wait.isWaitingForType<LoadContactsAction>()`, and a package that
  supplied one return type. Two `unused_import`s in a file under the placement
  guard, repaired by the hand edit the command exists to avoid — and a facade
  imports one write-layer file per waiting getter, so this is the ordinary case.
  Which imports are still needed is now read rather than looked up: a URI
  resolves to a file, a file declares names and hands on what it exports, and a
  name in the surviving source keeps the import. Three things it takes to be
  right rather than merely safe — uses are read off the tree, so a word in prose
  is not one; a type is not an identifier on that tree; and a name can have two
  suppliers, so an import goes only when every name it still answers for is
  answered by an import that stays, which is `unused_import`'s own rule.
  Anything unreadable keeps the import. The same pass runs when a whole
  substate's selectors are unwired. Replayed against a real cleanup of nine
  selectors, the import list frx leaves is now the one that was fixed by hand.
  *(CLI)*

## 0.3.3

### Fixed

- **A generated waiting action could raise the wait barrier and never lower
  it.** `add-action -k waiting -m nonReentrant` wrote `with WaitingAction,
  NonReentrant`, and Dart runs one `after()` per class — the last mixin's.
  `NonReentrant.after()` releases its own lock without calling `super.after()`,
  so the barrier stayed up: the action finished and
  `isWaitingForType<T>()` remained true for the rest of the session, leaving
  every widget that reads it disabled. The file compiled, analyzed clean and
  passed its tests. `add-action` now emits `WaitingAction` last, and the
  template's own `WaitingAction` chains `super` in both hooks — reversing the
  order alone would only have moved the loss to the reentrancy lock, which the
  regression test pins. *(CLI + template)*

- **`graph` no longer calls a dispatched action an orphan.** The orphan list is
  the one place frx says "you can delete this", and it was reading dispatches
  out of the routed page walk, which draws an edge only where a dispatch is
  written as a named argument of `_Vm(...)`. Four ordinary shapes fell outside
  it: `onInit:` on the `StoreConnector`, a callback built in `builder:`, any
  connector no route registers (the `MaterialApp.builder` tree), and
  `StoreProvider.dispatch(context, X)` — whose action is the *second* argument,
  so the `BuildContext` was read as the thing dispatched. Two more came from
  the action reader: it took cascades from `reduce()` only, so a dispatch in
  `before()` / `after()` / a mixin's required override was invisible, and it
  *assigned* rather than appended per `reduce()` it met, so in a file with two
  action classes the second erased the first's. Dispatches are now swept from
  every file of the app's own packages — the rule the selector half of the same
  reader already applied, and states in a comment. Measured on a real project:
  eleven reported orphan actions, none of them dead. *(CLI)*

### Added

- **`graph` says when a whole connector is dead, instead of listing its
  actions.** A connector now has a node and a `builds` edge, so "no file
  constructs it" is a verdict frx can reach: on a real project six of eleven
  reported orphan actions were dispatched only from a `SettingsConnector` that
  nothing builds. Composition is matched on the class name rather than on a
  `*_connector.dart` import, because the file that constructs the app's root
  widget is not itself a connector — resolving through the import pattern
  called `AppConnector` unbuilt. In-degree, not reachability from a root: frx
  does not know which widget the root is, and being wrong about that would
  report a live screen as dead. *(CLI)*
- **`doctor` reports two selectors with one body.** What is left after
  `add-selector` correctly declines a taken name and the reader is added by
  hand under another: both are right, and together they are one fact under two
  names that the next change has to find twice. A warning, and
  character-for-character — two getters that compute the same thing differently
  are a judgement call frx has no business making. *(CLI)*
- **`remove --kind selector`.** `add-selector` had no inverse, and
  `selectors.dart` is under the placement guard, so the way out was a hand edit
  to a file frx complains about being hand-edited. Takes the address `graph` and
  `doctor` print (`SelectTheme.isWaiting`) or the bare name with `--state`, and
  refuses while another getter on the facade reads it. *(CLI + extension)*
- **`list-mixins` lists the mixins the project declares**, with the hooks each
  overrides and whether it passes the chain on — `WaitingAction` is the mixin in
  this architecture that must go last, and the command whose job is to say what
  combines with what could not see it. `--root` had been accepted and ignored;
  this is what it is for. *(CLI)*
- **The mixin-order rule is no longer only about `WaitingAction`.** An action
  that overrides `after()` without `super` in front of `NonReentrant` leaks the
  reentrancy key just as surely, with no barrier involved. Which hooks a mixin
  overrides is now derived from the async_redux source alongside the rest.
  *(CLI)*

- **`doctor` reports a `WaitingAction` whose cleanup never runs.** Three shapes:
  a `with` clause placing it before `nonReentrant` / `throttle` / `fresh`, an
  action overriding `before()` / `after()` without `super` (a class member beats
  the whole `with` clause), and a project `WaitingAction` declaration that does
  not chain — that file belongs to the project, so generating the clause
  correctly is not enough on its own. Errors, and not silenceable: they name
  async_redux's own mixins doing what its own source says they do. *(CLI)*
- **`list-mixins` says which mixins end the `after()` chain**, as a third note
  beside `implies` and `excludes`, and as `swallowsAfter` in `--json`. The set
  is derived from the async_redux source by the test suite rather than
  transcribed. *(CLI)*

### Changed

- **The docs say what actually enforces an excluded mixin pair**, after
  measuring rather than reading: `dart analyze` reports
  `private_collision_in_mixin_application`, and the compiler does not — the pair
  builds, so a test file the gate rejects still runs and async_redux's `assert`
  throws on the first dispatch of a debug build. An intermediate version of this
  note claimed the collision did not apply at all; it does. Pinned by
  `business/test/mixin_exclusion_test.dart`, since `tools` cannot import
  async_redux to check it. *(CLI, docs only)*

## 0.3.2

### Fixed

- **A transition subclass was not read as a route at all.** auto_route spells a
  transition by subclassing — a sheet over the screen behind it is
  `CustomRoute(opaque: false)`, and `MaterialRoute` / `CupertinoRoute` /
  `AdaptiveRoute` pick a platform transition — and `AppRouter` was matched on
  the base class name alone. A screen registered as any of the four was
  invisible to every reader at once: `list-routes` left it out, `doctor`
  reported its connector as unregistered, `remove` could not find it, and
  `flow --md` deleted its generated document as a page that had gone.
  `RedirectRoute` and `NamedRouteDef` carry no page, so they are still not
  screens. *(CLI)*

### Changed

- **The analyzer no longer walks the build output or the platform folders.**
  `build/`, `android/`, `ios/`, `web/`, `windows/`, `macos/` and `linux/` are
  excluded in every package the template ships, and `add-package` writes the
  same set into a package it creates. *(CLI)*

## 0.3.1

### Added

- **`frx upgrade`** replaces the installed binary with the newest release —
  same redirect, same `checksums.txt` check as `install.sh`, done from the
  binary itself. `--check` reports without installing and exits 1 when an
  upgrade exists, so it can gate a command. It is the only part of frx that
  opens a socket: no background check, nothing appended to unrelated output.
  *(CLI)*

### Fixed

- **The upgrade compared versions for inequality, not order,** so a source
  build made after a version bump but before its tag was published was told to
  upgrade backwards. A pinned `--version` still installs in either direction —
  naming a version is how you go back to one. *(CLI)*
- **A mirror that labels `.tar.gz` with `Content-Encoding: gzip`** made every
  upgrade fail as "tampered with", because Dart inflates what `curl` stores
  verbatim. *(CLI)*
- **Failure paths that left a mess:** a missing `tar` crashed with a stack
  trace instead of a sentence, a failed staging copy left a truncated binary
  beside the real one, and on Windows a failed swap could leave the install
  directory with no `frx.exe` and nothing saying where it went. *(CLI)*

## 0.3.0

### Fixed

- **`frx flow` lost whole regions.** A dispatch was found only where it was
  written inside the subtree of a `_Vm(...)` argument, so a callback built by a
  member of the same factory — the shape a list row takes the moment it needs
  one — was invisible, and a region with no interaction gets no lane and leaves
  the diagram. Measured on one page: six of eleven regions missing. The walk now
  follows calls and tear-offs into the file's own functions, and refuses to
  follow a name that anything nearer binds. *(CLI)*
- **What the map does not draw is now said.** Dispatches no use case accounts
  for are counted and reported — in `--json`, in the diagram, in the exported
  markdown and in the terminal — instead of being dropped. `frx flow` and the
  markdown export also stop claiming a page "has no dispatching callbacks" when
  the truth is that none could be followed. *(CLI)*
- **`frx doctor`'s equality rule was switched off by an unrelated element.** Any
  entry in `super(equals: [...])` that was not a bare field name — an integer, a
  string, another object's `hashCode` — made the whole list unreadable, and an
  unreadable list reports nothing. Only a spread genuinely hides membership now;
  everything else is read, and a field compared only through something derived
  from it (`ids.length`) is reported as that rather than as absent. *(CLI)*

### Added

- **A one-line install for the CLI.** `install.sh` (macOS, Linux) and
  `install.ps1` (Windows) download the release for the running platform, verify
  it against the release's `checksums.txt`, and put `frx` in `~/.frx/bin`
  (`%LOCALAPPDATA%\frx\bin`). No Dart SDK required — the binary is
  self-contained, template included.
- **Native binaries per platform**, attached to every GitHub release: macOS
  arm64 and x64, Linux x64 and arm64, Windows x64. The Linux ones are built
  inside Dart's own `dart:stable` image — Debian bookworm, glibc 2.36 — rather
  than on the runner, whose glibc is always the newest thing GitHub hosts and
  would refuse to start on anything a year behind. Debian 12, Ubuntu 24.04 and
  Fedora 38 upwards; below that, build from source with `dart install`.
- **The extension finds an installed binary in `~/.frx/bin`.** It already
  searched `PATH` and `dart install`'s directory as *files* rather than spawning
  a bare name; the installer's directory joins them, because the `PATH` line it
  adds to your shell profile is exactly what a Dock- or Start-menu-launched
  editor never reads. `dart install`'s directory is still searched first: on a
  machine with both, the locally built binary belongs to somebody working on frx
  itself.

### Changed

- **"Could not find the frx CLI" now leads with the download.** It used to say
  `dart install .` in `tools/`, which is a dead end for anyone who arrived from
  the Marketplace and has no checkout.

## 0.2.0

- Everything up to this point. The extension was distributed as a `.vsix` from
  the repository; this is the first version prepared for the Marketplace, with
  the icon, categories and workspace-trust declaration a listing needs. See the
  [commit history](https://github.com/pro100andrey/flutter_redux_templates/commits/main/tools/vscode)
  for what came before.
