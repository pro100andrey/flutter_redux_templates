# frx — the dev CLI for this Flutter Redux monorepo

`frx` scaffolds every artifact of this architecture **and wires it in** by
editing the source AST — the `AppState` field + `initial()` entry, the
`selectors.dart` facade, the `AutoRoute` registration and the auth guard — so
nothing is connected by hand. It also renames, removes, audits, and completes.

Parsing (not resolving) the analyzer AST is enough to read and locate nodes, so
`frx` is fast and needs no package resolution at runtime. Edits are computed as
precise character-offset splices and normalized with `dart format`.

- **Companion VS Code extension:** [`vscode/`](vscode/) wraps every command in
  editor UI (F2 rename, tree view, doctor → Problems, watch toggle, a wiring
  map). See its [README](vscode/README.md).

---

## Install & run

**To just use frx, install the binary — you do not need this checkout, or a Dart
SDK:**

```bash
# macOS · Linux
curl -fsSL https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.sh | sh
```

```powershell
# Windows
irm https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.ps1 | iex
```

It resolves the latest release, verifies the download against that release's
`checksums.txt`, and installs into `~/.frx/bin` (`%LOCALAPPDATA%\frx\bin`),
putting that on your `PATH`. On macOS and Linux it also links `frx` into
`~/.local/bin` when that is on `PATH` already: a profile is read by the shells
you type in, and an editor started from the desktop or an agent may find `frx`
only there. Afterwards `frx upgrade` does the same job
from the binary itself — same redirect, same checksum, and it replaces itself in
place rather than re-running the script; a download whose line in
`checksums.txt` does not name it exactly, or that cannot be made executable, is
never swapped in. `--version`, `--dir` and `--no-modify-path` (no profile line,
no link) override each step
(`-Version`, `-Dir`, `-NoModifyPath` for the PowerShell script, which then prints
the lines that add the folder to your user `PATH` without disturbing its other
entries); `FRX_DOWNLOAD_BASE` points it at an internal mirror of the release
assets.

`frx --version` names the build and not only the release —
`frx 0.4.0 (678d5db, 2026-09-27)`, the commit and its date. A binary compiled
over uncommitted source says `678d5db+changes`; one from `dart install` or
`dart run` says `unstamped build`.

Working **on** frx — building it from this checkout, the task runner, the
architecture and the tests — is in [CONTRIBUTING.md](CONTRIBUTING.md).

Every command works from **anywhere inside the monorepo** — `frx` walks up to
find the repo root. Pass `--root <dir>` to override.

---

## Command map

Every command but `create` and `completions` has a short alias, in the second
column. `frx --help` lists the commands, and `frx <command> --help` every flag.

| Command | | What it does |
| --- | --- | --- |
| **Start a project** | | |
| `create` | | This monorepo under a new name — packages, wiring and every platform identifier |
| `add-package` | `apkg` | Put an optional workspace member back — `models`, `http_client`, `storage` — spliced into the root `workspace:` and into whoever depends on it |
| **Create & wire** | | |
| `add-substate` | `as` | AsyncRedux substate (value / search / table) + `AppState` & selectors wiring |
| `add-page` | `ap` | Page + `@RoutePage()` connector + `AutoRoute` in `AppRouter` |
| `add-tabs` | `at` | `AutoTabsScaffold` shell + tab pages + nested route |
| `add-action` | `aa` | `ReduxAction` into a substate (sync / async / waiting, `--mixin`) |
| `add-model` | `am` | freezed model, or sealed union with `--case` ×N |
| `add-enum` | `ae` | Plain enum in `models` |
| `add-service` | `asvc` | Service + Redux dispatcher pair |
| `add-retrofit` | `ar` | Retrofit `@RestApi` client |
| `add-widget` | `aw` | Widget in `ui` — `-k` picks the archetype, `--dir` the folder |
| `add-connector` | `ac` | A `StoreConnector` in `app` that builds a widget `add-widget` wrote |
| `add-nav` | `an` | Wire a navigation hop between two pages — callback, dispatch, params |
| `add-theme-extension` | `ate` | `ThemeExtension` in `ui` |
| `new` | `i` | Interactive wizard over all of the above |
| `batch` | `bat` | Wire a declared list of artifacts in **one transaction** (file or stdin) |
| **Edit existing** | | |
| `add-field` | `af` | Add a field to a substate's `@freezed` state (+ setter) |
| `add-selector` | `asel` | Add a computed getter to a substate's `Select<Pascal>` |
| `rename` | `mv` | Rename a substate/page — files, classes, **every** wiring reference |
| `remove` | `rm` | Delete any artifact — substate, page, state field, selector, action, model, widget, connector, service — **and unwire it** |
| **Inspect** | | |
| `list-substates` | `ls` | Substates composed into `AppState` (table or `--json`) |
| `list-routes` | `lr` | Routes registered in `AppRouter` (table or `--json`) |
| `list-widget-dirs` | `lwd` | The `ui/lib` folders that hold widgets — what `add-widget --dir` suggests |
| `list-mixins` | `lm` | The action mixins, what each implies and what it excludes |
| `which` | `w` | Resolve an identifier (class/route/field) → its artifact |
| `flow` | `fl` | Diagram use cases (`<page>`), the navigation map (`--routes`), or export both (`--md`) |
| `graph` | `g` | The whole app as one graph — nodes, edges, and what frx could not resolve |
| `doctor` | `dr` | Audit wiring drift, codegen & placement; `--fix` auto-repairs |
| `check` | `ck` | Whether the wiring of the given files is whole — silent when it is; what an agent's hook runs after a write |
| **Workflow** | | |
| `watch` | `wa` | `build_runner watch` from anywhere (workspace or `--package`) |
| `upgrade` | `up` | Replace this binary with the newest release (`--check` asks without installing; needs `tar`) |
| `update-skills` | `us` | Rewrite `.claude/skills/` from this frx's own commands — what `doctor --fix` runs for a stale tree |
| `completions` | | Shell completion script for bash / zsh / fish |

---

## Shared flags & conventions

**Names take any casing.** `myProfile`, `my_profile`, `MyProfile`, and
`my-profile` all resolve to the same artifact.

| Flag | Applies to | Meaning |
| --- | --- | --- |
| `--dry-run` | every writing command but `remove` / `rename` | Print the plan, write nothing |
| `--force` / `-f` | scaffolders | Overwrite existing files (`add-field -f` instead retypes a field that exists) |
| `--apply` / `-a` | `remove` / `rename` | Carry out a destructive op (previewed by default). `--force` is still accepted, undocumented, for scripts written before the rename |
| `--format` | everything that writes | Run `dart format` on the changed files (default **on**; `--no-format` to skip). In a file that was there before, lines the command did not write stay as they were, formatted or not |
| `--build-runner` / `-b` | codegen artifacts, `add-field`, `rename`, `remove`, `batch` | Run `build_runner` right after — or hand it to a running watch. `--no-build-runner` says no, whatever `.frxrc` says |
| `--diff` | `rename`, `remove`, `add-field`, `add-selector`, `add-nav`, `update-skills` | Print a unified diff of the change |
| `--doc` | `add-field`, `add-selector` | What the field or getter is, in words: a `///` comment above it, and for a field above its getter too. None is written without it |
| `--no-selector` | `add-field`, `add-action -k waiting` | Skip the `Select<Pascal>` getter (on by default — a field a connector cannot read, or a waiting action a page cannot ask about, is half-wired) |
| `--json` | everything that reads, everything that writes | Machine-readable output — findings for a read, the changeset for a write (see [Machine-readable output](#machine-readable-output)) |
| `--root <dir>` | all | Repo root to resolve from (default: walk up from cwd) |

Exit codes: `0` ok · `64` usage error · `70` "can't do this here" (not in a
project, collision, not wired, rolled back) · `1` a check found what it looks
for — `doctor` errors, `graph --fail-on-orphans`, `flow --md --check`,
`upgrade --check`, and `which` when nothing wired answers. A `70` reads the same
from every command — `✗ …` on stderr. Every command checks its arguments before
it looks for the project, so a missing name is `64` even outside one. A name
`remove` or `rename` finds more than one artifact for is `64` as well, with the
reason as the last line and no usage text after it.

**A write applies completely or not at all.** Wiring a navigation hop is five
edits across two packages, four of which alone leave code that does not compile,
so a partial write is the defining risk rather than a corner case. Every command
that changes files hands one changeset to one applier, which records how to undo
each step as it goes; a failure anywhere unwinds it and exits `70` (an unwind
that itself fails lists what it left in the tree, and exits `70` too). Deleted files
and folders are restored — content is captured immediately before removal, which
is what makes the delete-before-write order (a forced re-creation clears the
folder it is about to repopulate) recoverable rather than merely ordered. So a
failed write is indistinguishable from a write never attempted, and **a zero
exit code means the whole changeset landed**.

A file already there is a collision, refused before anything is written. `Use
--force to overwrite.` follows only on the commands whose `--force` overwrites —
the editor offers an overwrite on that line and no other; a command with no
`--force` says `Move it away or remove it first.` instead. A move onto an
existing file, or of one that is gone, is refused whatever the flags. A preview
(`--dry-run`, or `remove`/`rename` without `--apply`) is refused the same way,
exit `70`: the human one shows its plan first with each blocked line marked `✗`,
and a `--json` one prints nothing on stdout.

What the transaction does *not* cover: `dart format`, the `docs/flows` refresh
and `build_runner` run **after** it and roll nothing back. Undoing a correct edit
because a formatter failed is the worse outcome, so each leaves the change in
place and says what went wrong on stderr. A format or refresh that fails is a
warning, and the exit stays `0`. A build asked for with `-b` that fails exits
with build_runner's code, and one whose `dart` cannot start exits `70` — both
over a changeset that did land: the report is printed as usual (`--json`
included), and a `✗` line says the files are written and the build is what did
not happen, with the command to run. On Windows `dart` is
found the way the editor extension finds it: a Flutter-only install puts a
`dart.bat` on `PATH` that a process cannot start directly, so frx looks for
`dart.exe`, then the SDK Flutter caches beside the batch file.

[`frx batch`](#a-feature-at-a-time--frx-batch) widens the boundary rather than
nesting one: a whole declaration of intents becomes a single transaction, so a
failure at the fifth intent leaves nothing of the first four.

---

## Machine-readable output

`--json` on a **reading** command describes what it found; each keeps its own
shape (`doctor` emits findings, `graph` a node/edge graph, `which` a match).

`--json` on a **writing** command emits the changeset — **one format in two
states**. With `--dry-run` (or, for `remove`/`rename`, without `--apply`) it is
marked `"applied": false`; carried out, `"applied": true`. There is no second
format for results, and that is only honest because [application is
atomic](#shared-flags--conventions): with no partial state to describe, the
result *is* the plan plus a marker.

```jsonc
{
  "command": "add-page",
  "applied": true,
  "changes": [
    { "op": "create", "path": "/repo/ui/lib/pages/settings_page.dart",
      "diff": "--- a/ui/lib/pages/settings_page.dart\n+++ b/…" },
    { "op": "edit", "path": "/repo/app/lib/navigation/app_router.dart",
      "diff": "…" }
  ],
  "warnings": [],
  "build": {
    "package": "/repo/app", "command": "cd app && dart run build_runner build",
    "ran": false, "handedToWatch": true, "watchPid": 41231,
    "failed": false, "error": null
  }
}
```

- **`command`** is the command's full name, whichever spelling ran it — `frx as`
  reports `add-substate`.
- **`op`** is one of `create`, `overwrite`, `edit`, `delete`, `delete-directory`,
  `move`. A `move` also carries `from`.
- **`path`** is absolute, like every other `--json` producer here, so the editor
  can open it without resolving anything. The paths inside a **`diff`** are
  repo-relative, the way a unified diff has always named its file.
- **`diff`** is a unified diff, not file contents: whole contents would make the
  payload two source files large per file touched. A `delete` and a `move` carry
  none — the operation and the path already say the whole of what happens, and a
  removal rendered as an all-minus diff is the whole-file payload under another
  name. In the planned state the diff is the only way to see a change that has
  not happened yet.
- **`warnings`** is always present, empty when there is nothing to say: what
  the human report prints as `⚠` lines — a `--public` page whose guard frx
  could not find, an `add-field` step it skipped or left undone, the
  files a `remove` leaves naming what it takes away. A batch's are every
  intent's, in order.
- **`build`** appears when the command's artifact needs codegen, always with the
  same seven fields. `ran`, `handedToWatch`, `watchPid`, `failed` and `error`
  describe an **event**, and a plan has had none: in the planned state they
  read `false`, `false`, `null`, `false` and `null` because nothing was applied
  — *not* as a prediction that no watch is running. `watchPid` is
  present-and-null rather than omitted, so the field set never depends on what
  happens to be running.
- **The exit code carries the whole truth, with one stated exception.** Zero
  means the entire changeset landed; non-zero means none of it did, and the
  reason is on stderr. A consumer that only needs to know whether it worked
  never parses anything. The exception is the build after the write: a `-b`
  build that fails, or whose `dart` cannot start, exits non-zero over a
  changeset that landed — build_runner's code, or `70` — and the object is
  printed all the same: `"applied": true`, `build.failed: true`, `build.error`
  saying which. `build.ran` is `false` when `dart` never started.

**Compatibility is additive-only, with no version number.** Fields are never
removed or repurposed; new ones may appear at any time, and **a consumer must
ignore fields it does not recognise**. The rule is the binding part — a version
number with no stated rule is decoration, as the Dart analyzer's own
undocumented format version demonstrates.

**Rule — machine output describes the file tree.** So a process fact belongs in
the result of the command it affected, not in a later report about the project.
The case it decides: a build **handed to a running watch** is reported in
`build.handedToWatch` here, not by `frx doctor`. Around a live watch commands
stand down and hand the build over, and an agent needs that at the moment it
acts rather than when it audits later. (`doctor` keeps the converse: an
*orphaned* watch is a standing property of the machine, so it belongs to the
audit.)

**One stated exception: `frx new` has no `--json`.** It is a dialogue, and it
prints the flag-driven command it is about to run — so a non-interactive caller
uses *that* command, with its own `--json`, instead. Every other command that
writes accepts the flag, and `frx_command_test.dart` fails if one does not.

---

## Start a project — `frx create`

```bash
frx create my_app                                  # → ./my_app
frx create my_app --org com.acme --title 'My App'  # identity for a real project
frx create my_app -t ~/work/my_app --dry-run       # see what it would write
frx create my_app --without models,http_client     # leave the optional ones out
```

Materialises **this monorepo** under a new name: packages, wiring, docs, and
every platform folder with its identifiers already yours.

```text
✓ Created "my_app" in my_app
  536 files · 63 replacements · 1 path(s) renamed
  com.acme.my_app · "My App"
```

`<project_name>` is lower_snake_case — it becomes the Dart package name and the
stem every platform identifier derives from. `--org` is the reverse-DNS prefix
(Android `applicationId` and `namespace`, the Apple bundle identifier, the Kotlin
package **and its directory**). `--title` is what a person sees, on the device and
in the app's own AppBar, and it defaults to the project name in Title Case —
`acme_crm` gives "Acme Crm" where you meant "Acme CRM", so pass it.

Apple gets the camelCase spelling of the name (`com.acme.myApp`), because that is
what Flutter itself derives; everything else gets the snake_case one.

Both are checked against every platform they end up in, before anything is
written. Each `--org` segment must be letters and digits, starting with a letter
— Android refuses `-`, Apple refuses `_` — and no Java or Kotlin keyword:
`--org in.co.acme` is refused, because `package in.co.acme…` does not compile in
`MainActivity.kt`. The project name is held to the same keywords (`fun`, `val`,
`when`), since it ends the application id.

**The template is this repository, embedded.** `frx create` needs neither a
checkout nor a network: the archive is packed by [mold](https://pub.dev/packages/mold)
into `lib/src/template/template.g.dart` and carries its own `mold.yaml`, which is
where every rename is declared. The source has no placeholders in it — the
template stays lintable and current by being the thing we actually use, and the
renaming lives beside it rather than inside it. (Repacking it is in
[CONTRIBUTING.md](CONTRIBUTING.md#repacking-the-embedded-template).)

**`--without` is what makes the optional packages optional.** `models`,
`http_client` and `storage` each have an `add-package` that puts them back; until
`--without` there was no way to produce a project that lacked one, so a project
that never talks to a server carried two packages it did not use.

```text
✓ Created "my_app" in my_app
  322 files · 61 replacements · 1 path(s) renamed
  com.example.my_app · "My App"
  without models — `frx add-package <kind>` puts one back
```

Leaving a package out deletes its directory, drops its `workspace:` entry and
withdraws the path dependency from every package that declared it — five edits
that have to agree, or `pub get` fails on the first one missed.

**What may be left out is read off the archive, not listed here**: a package can
go if no Dart file outside it imports it. So `--without storage` is refused —
`business` imports it in three places and the project would not compile — and by
the same rule `http_client` stops being droppable the day something wires it up.
The refusal names the importing files and writes nothing.

Round-tripping is a test: `create --without models` followed by
`add-package models` restores `business/pubspec.yaml` and
`http_client/pubspec.yaml` byte for byte, sorted position included. The root
pubspec regains the member but not its place in the list — that order is
dependency order, which nothing can re-derive.

**What it deliberately leaves behind** is this repository's machinery: `tools/`
(this CLI and the extension — installed once, used across every project it makes)
and `.github/` (a CI with a `tools:` job in it, which would arrive broken). A
generated project brings the product and the architecture, and writes its own CI.

**Two things it deliberately does not rename.** The package names — `app`,
`business`, `ui`, `models`, `storage`, `localization`, `http_client` — name
architectural roles rather than your project, and this CLI hardcodes them in
hundreds of places. And its own identity token `flutter_application_1`, which is
exactly what `flutter create flutter_application_1` emits, so the platform folders
can be regenerated at a Flutter upgrade and diffed against ours.

---

## Create & wire

### Substate

```bash
frx add-substate my_profile --kind value -b     # single nullable value + SetValueAction
frx add-substate results --kind search          # query + IList<int> view + SetQueryAction
frx add-substate users --kind table -b          # byId IMap table + view + Add…/Retrieve… actions
```

One command creates the folder **and wires it in** — no hand-editing:

- `business/lib/redux/my_profile/models/my_profile_state.dart` — a `@freezed`
  state class (flavour picked by `--kind`).
- `business/lib/redux/my_profile/actions/…` — starter `ReduxAction`s.
- **`AppState`** gets the import, the `required MyProfileState myProfile`
  factory field, and the `initial()` entry.
- **`selectors.dart`** gets a `SelectMyProfile` extension type wired into the
  `Select`/`Selectors` facade.
- **`store.dart`** gets its line in the persistor's change log — the one the
  action logger prints as `Δ myProfile`. Skipped for a project that removed the
  block. `remove` takes the line away again.

`-b` runs `build_runner` right after (or let the watch regenerate on save).

Every action mixes in a getter per slice, so a slice cannot be named like a
member an action already has: `value` (the payload every setter takes), a
public member of async_redux's `ReduxAction` or `VmFactory` (`store`), or one a
project action declares (`locale`) is refused with its owner named.

### Page & tabs

```bash
frx add-page my_profile -b               # protected (default)
frx add-page intro --public              # reachable while logged out (auth guard)
frx add-page details -p id:int           # typed path param → /details/:id
frx add-page order -p id:int -p ref:String --path /orders/:id/:ref
frx add-tabs dashboard -t home -t profile -b   # AutoTabsScaffold + tab pages
```

`add-page` generates the dumb page (`ui/lib/pages/…`), the `@RoutePage()`
connector (`app/lib/connectors/…`), and the `AutoRoute(…)` entry in
[`AppRouter`](../app/lib/navigation/app_router.dart). `--public` also adds the
route to the guard's `_authArea`. A typed `Page` suffix is dropped rather than
doubled — `settings_page` is `SettingsRoute`, and `add-tabs … -t BasketPage`
lists the `BasketRoute` it registers. Names are compared after that, so a
usage error (`64`) refuses what would compile and break: two `-p` that are one
field (`user_id`, `userId`), a `-p vm` or `-p context` (the names the connector's
builder and the page's `build` bind), a tab given twice, or a tab named like
its shell.

A tab child's `path` is relative to its shell, so `frx` reports the composed one
— `AutoRoute(page: ProfileRoute.page, path: 'profile')` under `/account` lists
as `/account/profile`. Printing what the source says would state an address the
router never serves. When the shell declares no `path:` at all, auto_route
derives one from its page name and frx cannot know it, so the child reads
`…/profile` rather than a guess.

`add-page` writes a plain `AutoRoute`, but everything that *reads* the router —
`list-routes`, `doctor`, `flow`, `remove`, `rename` — also counts the four
transition subclasses, because auto_route spells a transition by subclassing
rather than by argument: `CustomRoute` (a sheet over the screen behind it, via
`opaque: false`), `MaterialRoute`, `CupertinoRoute`, `AdaptiveRoute`. Hand-edit
a registration into one of those and the screen stays visible to all of them.
`RedirectRoute` and `NamedRouteDef` carry no `page:` and are not screens, so
they are not listed and `remove` will not touch them.

A connector that is not where `add-page` put it is found through the router's
import of it — a file that declares the connector's class, not just one of its
name — and its page is the file the connector imports that declares the page's
class, or `ui/lib/pages/` when none does. Move both into `auth/` and `remove`,
`rename` and `add-nav` follow them there, as `list-routes`, `flow` and `doctor`
follow the connector; `add-nav` writes its imports relative to where the
connector now sits.
`list-routes --json` gives `"connector": null` for a route whose connector is
not on disk, rather than a path to nothing.

### Navigation between pages

```bash
frx add-nav catalog item                 # CatalogPage gains onTapItem
frx add-nav catalog item --via onOpen    # name the callback yourself
frx add-nav splash home -k replace       # GoAction.replace, no back to it
frx add-nav catalog item --dry-run --diff
```

`--via` becomes a field on the view-model and a parameter on the page, so it is
held to the rule every written name is — a Dart identifier, not a reserved or
built-in word (`class`, `required`), and not a member the page widget already
has (`key`) — rather than written into two packages before anything complained.
The hop changes navigation, so `docs/flows/` is regenerated with it — same
post-write stage as `add-page`.

`add-page` creates screens and `flow --routes` draws the hops between them —
`add-nav` writes the hop. It is five edits over two packages, and four of the
five leave code that does not compile:

- the callback field on the connector's `_Vm`,
- the `dispatch(GoAction.push(ItemRoute(...)))` that fills it,
- the argument handed down in `builder:` (dropping a `const` that can no longer
  hold),
- the parameter and field on the dumb page,
- the two imports the route and `GoAction` need.

**The destination's parameters come along typed.** They are read from its
connector's fields, not from the `:id` segments of the path: the path says a
parameter exists, only the field says it is an `int`. So pushing a route
declared `/item/:id` yields `void Function(int) onTapItem` and
`ItemRoute(id: id)`, wired end to end.

When the connector builds its page in a form frx does not recognise — through
an import prefix (`ui.CatalogPage(...)`), as a tear-off — the hop is refused
whole, naming the connector: adding the page's parameter without the argument
that fills it would leave the connector not compiling behind a success. So is
the converse, a page whose file frx cannot find (imported through a barrel,
say).

What the page *does* with the callback is left alone — which button calls it is
the one part of this frx cannot know.

### Actions

```bash
frx add-action fetch_profile -s my_profile -k async
frx add-action save -s my_profile -k waiting          # extends Action with WaitingAction
frx add-action search -s results -k async -m debounce # async_redux behaviour mixin
frx add-action submit -s form -m checkInternet -m retry
```

Every generated action extends the app's own `Action`
([`common/action.dart`](../business/lib/redux/common/action.dart)) — the base
that carries `deps`, `env` and the `Selectors` facade.

`--state` names a slice, and the state file is what makes a folder one:
`-s common` (or `models`, `services`) is refused with the slices there are,
rather than writing a reducer into shared code.

**`-k waiting` also adds the substate's `isWaiting` getter** to its
`Select<Pascal>` in `selectors.dart`:

```dart
bool get isWaiting => _state.wait.isWaitingForType<SaveProfileAction>();
```

That is [the completion boundary](CONTRIBUTING.md#the-completion-boundary) rather than a
convenience: a waiting action's only observable aspect is whether it is running,
so a page that cannot ask is half-wired exactly the way a field with no reader
is. `--no-selector` opts out, the same spelling `add-field` uses.

The getter is **always named `isWaiting`, and an existing one is never
overwritten** — that matches the four already hand-written in this template, one
per waiting action. A second waiting action in the same substate is told the name
is taken and named in the report, so you can add a reader for it by hand; naming
the getter after the action would make those four an exception to their own rule,
and naming only the later ones differently would make a selector's name depend on
the order the artifacts happened to be created in.

`--mixin` (`-m`, repeatable) attaches async_redux behaviour mixins. Dependencies
are added automatically (`noDialog` → `checkInternet`, `unlimitedRetries` →
`retry`), and the type argument is left off: Dart infers it from the mixin's
`on ReduxAction<St>` constraint.

| Mixin | |
| --- | --- |
| `checkInternet` | Check connectivity in `before()`; error dialog when offline |
| `noDialog` | With `checkInternet`: fail without the dialog |
| `abortWhenNoInternet` | Abort silently when offline |
| `nonReentrant` | Ignore a dispatch while the same action runs |
| `retry` | Retry a failing `reduce()` with exponential backoff |
| `unlimitedRetries` | With `retry`: never stop |
| `unlimitedRetryCheckInternet` | Retry forever, treating offline as a failure to retry |
| `debounce` | Run only after a pause in dispatches |
| `throttle` | Drop dispatches while a recent run is fresh |
| `fresh` | Skip the run entirely while the last result is still fresh |
| `sequential` | Run one at a time, in dispatch order — a FIFO queue per key |

**Some combinations do not pass the gate.** async_redux makes groups of these
mutually exclusive by having them collide on a private member, so `dart analyze`
reports `-m debounce -m retry` as `private_collision_in_mixin_application`.
`add-action` refuses such a pair up front instead of scaffolding a file the gate
will reject. The *compiler* is more permissive than the analyzer here — the pair
builds, so `flutter test` on it runs and async_redux's own `assert` throws on
the first dispatch, in a debug build only. The exclusive groups are
`fresh`/`throttle`/`nonReentrant`, `checkInternet`/`abortWhenNoInternet`,
`debounce`/`retry` — with `unlimitedRetryCheckInternet` excluded from all of
them — and `sequential`/`debounce`, `sequential`/`unlimitedRetryCheckInternet`.
`sequential` is the pair only the runtime refuses: its marker in async_redux
names no partner, so the analyzer lets `with Sequential, Debounce` through and
the first dispatch asserts. `add-action` refusing it up front is the one
refusal a release build gets.

**And one combination is a matter of order, not of pairing.** Dart runs one
`after()` per class — the last mixin's — so a mixin that overrides it without
calling `super.after()` ends the chain, and anything mixed in before it never
cleans up; none of that is a compile error, an assert or an analyzer hint.
Through async_redux 28.1, `nonReentrant`, `throttle` and `fresh` did exactly
that:

```dart
class SendVoiceAction extends Action with WaitingAction, NonReentrant {}  // dead under 28.1
class SendVoiceAction extends Action with NonReentrant, WaitingAction {}  // right
```

The first finished and left `isWaitingForType<SendVoiceAction>()` true for the
rest of the session — a button that never re-enabled. Since 28.3.1 every mixin
async_redux declares chains to `super.after()` (the template requires ≥ 28.4),
so nothing is marked today; the rule stays, because it costs nothing and covers
the next mixin that does not. `add-action` emits `WaitingAction` last;
`list-mixins` marks any mixin that ends the chain; `doctor` reports a clause
that has it wrong. It works only because the template's own `WaitingAction`
calls `super` in both hooks, which `doctor` also checks — that file belongs to
the project, not to frx.

```bash
frx list-mixins            # each one, what it implies, excludes, and whether
                           # it ends the after() chain
frx list-mixins --json     # {mixins:[{name,clause,summary,implies,conflictsWith,
                           #           swallowsAfter}]}
```

`conflictsWith` folds the implications in, so it can be applied pairwise:
`noDialog` shares no group with `abortWhenNoInternet`, but the `checkInternet`
it implies does, and the pair is refused. That is what lets the editor's
multi-select *narrow as you pick* without re-deriving async_redux's rule — and
why the table, the `--help` text and the picker all read from one place now
rather than each carrying a hand-typed copy that had drifted to eight of ten.

The mixins async_redux ships for optimistic updates, polling and server push
(`OptimisticCommand`, `OptimisticSync`, `OptimisticSyncWithPush`, `Polling`,
`ServerPush`) are **not** offered: each requires four or five abstract members
whose bodies only you can write, so a scaffold would emit stubs rather than
working code.

### Models, enums, services, clients, widgets

```bash
frx add-model money --serializable               # freezed model + fromJson/toJson
frx add-model result -c loading -c success -c failure   # sealed union (≥2 --case)
frx add-enum status -v pending -v running -v done
frx add-service sync                             # service + Redux dispatcher pair
frx add-retrofit users -b                        # Retrofit @RestApi client
frx add-theme-extension spacing -b               # ThemeExtension (ui)
```

`add-model` and `add-enum` write into `models`, and in a project created
without it they refuse, naming `frx add-package models`.

**A service is two halves, and the split is the point.** A service is what pushes
*into* the app — a platform stream, a socket, a timer — as opposed to an action,
which fires because the app asked. `add-service` writes both halves into
`redux/services/<name>/` — `sync` and `sync_service` both land in `sync/`:

- `<Name>Service` talks to the outside world and **knows nothing of Redux**. It
  declares `<Name>ServiceListener` — what it needs from whoever is listening —
  beside itself, so the dependency points inward at it rather than out.
- `<Name>Dispatcher` implements that interface and is **the only half holding the
  `Store<AppState>`**, turning an event into a dispatch.

That is an Observer, with the subject naming the contract. The interface is named
for the role (*something the service notifies*) and the class for what it does
(*it dispatches*), which is what leaves room for a second listener — a test
double, a logger — that listens without dispatching.

Neither half is wired for you: add the field to `AppDependencies` and the
`start()` call to its `warmUp()` yourself. Unlike an unwired substate, `doctor`
has nothing to say about a service that never got composed.

### Widgets

```bash
frx add-widget exercise_card -k view --dir cards   # → ExerciseCard
frx add-widget pin -k field --dir inputs           # → PinFormField
frx add-connector exercise_card                    # → ExerciseCardConnector (app)
frx list-widget-dirs                               # folders already in use
```

One file per widget, in `ui/lib/<dir>/`, named with every word of the name —
`x_axis_label` writes `x_axis_label.dart` and `XAxisLabel`, and `XAxisLabel`
reads back as the same three words.

`-k` picks what the widget takes in and which primitive it wraps:

| `-k` | Takes | Wraps | Class |
| --- | --- | --- | --- |
| `field` | `FieldVm<T>` | `InputFormField` | `<Name>FormField` |
| `choice` | `ChoiceVm<T>` | `ChoiceFormField` | `<Name>FormField` |
| `action` | label + `VoidCallback?` | `Button` | `<Name>Button` |
| `view` | a render model | — | `<Name>` (+ `<Name>Vm`) |
| `container` | `child` | — | `<Name>` |

A widget that fits none of them is a sign the package is missing a primitive.
The suffix is added, not doubled: `pin`, `pin_field` and `pin_form_field` all
yield `PinFormField`.

`--dir` is required. The old default filled `ui/lib/widgets/` with nothing while
every real widget was placed by hand into a folder named for what it *is*.
Completion and the editor's picker list the folders already in use; a name that
does not exist yet creates one (`lower_snake_case`), and the folders that hold
something other than widgets — `theme`, `models`, `generated`, `l10n`, `pages`
— are refused.

**A connector builds a widget that exists**, so `add-widget` comes first.
`add-connector` finds the widget in whichever `ui/lib/<dir>/` holds it, by the
class its file declares or by the file's name in any casing — the kind's suffix
included, so `add-connector pin` builds `PinFormField` — then imports it and
constructs that class in `builder:`. Not `const`,
and with a `TODO` where the arguments go: every kind takes one, and which `_Vm`
field feeds it is yours to say. No widget of that name is refused with the
`add-widget` line to run. A name several widgets answer to exits `64` listing
one `frx add-connector <folder>/<file>` per candidate; that path, with or
without `ui/lib/` and `.dart`, names the widget outright:

```bash
frx add-connector containers/auth_from_container   # → AuthFormContainerConnector
```

### A feature at a time — `frx batch`

```bash
frx batch feature.json            # apply, in one transaction
frx batch feature.json --dry-run  # the combined plan, kept out of the tree
cat feature.json | frx batch -    # from standard input
frx batch feature.json --json     # the combined plan in the machine write format
```

```json
{
  "intents": [
    { "command": "add-substate", "args": ["cart"], "options": { "kind": "table" } },
    { "command": "add-page", "args": ["checkout"], "options": { "public": true } },
    { "command": "add-action", "args": ["submit"],
      "options": { "state": "cart", "kind": "waiting" } }
  ]
}
```

Each intent is a command you would have typed, as data: its `command` (full
name or the short one the shell takes — `as`, `ap`), its positional `args`, and
its `options` (`true` → `--flag`, `false` → `--no-flag`, or nothing for a flag
that has no negation — `"public": false` is `--public` left off — a string or
number → `--flag value`, a list → the flag repeated). `.frxrc` defaults apply to
each intent as they would to the command typed.

**One rollback boundary where eight invocations are eight boundaries.** That is
what a batch is for — not fewer keystrokes. A failure at the fifth intent leaves
nothing of the first four: the whole batch is
[one transaction](#shared-flags--conventions).

**Intents apply in the order written, and fail loudly.** `add-action` refuses a
substate that is not there and `add-nav` refuses a destination that is not
registered, so a prerequisite has to come before what needs it. Atomicity is what
makes the refusal free — the batch stops, nothing is written, and the author fixes
the order. Topological sorting was rejected on **visibility** rather than
difficulty: silently reordering would hide a prerequisite that belongs to the
architecture, not to frx's internals.

**Scope is the creation commands only.** Every `add-*`, including the field,
selector and navigation commands — they are the ordering case and cannot be
excluded without removing the point. `rename` and `remove` are **refused with the
reason**: a declaration file that deletes artifacts is a different class of risk,
nothing asked for it, and the asymmetry runs one way — widening later is additive,
narrowing after release is a break.

**The dry-run gate belongs to the batch.** An intent carrying `--dry-run`,
`--json`, `--build-runner` or `--format` is refused — in its `options` or spelled
into its `args`, since either reaches the command. Those flags decide *when or
whether* the batch writes, so a per-intent one would make the batch partly a
rehearsal. An intent asking for `--help` is refused too, pointing at `frx
<command> --help`.

Codegen runs **once** after the batch, outside the transaction, once per package
it wrote, each package after the ones its pubspec depends on. A build that fails
does not stop the others — a package left unbuilt behind a failing one is one
more thing to find out alone — and the batch exits with the first failure's
code, the transaction staying applied. The human report ends with a line per
package; the machine result's `build` object names the **first** — its `ran`,
`handedToWatch` and `failed` are aggregated across all of them, because those
are what a consumer acts on and reporting only the first package's outcome
could say nothing was handed to a watch while another package's build had been.

**The dry run is the batch applied and unwound.** It has to be: `add-action`
refuses a substate that is not there, so intent five's plan does not exist until
intents one to four have happened. So a dry run really does touch the tree, inside
the transaction, and restores it — the same rollback the failure path uses, with
formatting and codegen skipped. Worth knowing rather than glossing: a dry run
killed mid-flight leaves the tree changed, and so does an unwind that cannot
restore a file — which says so rather than `nothing kept`, lists what is still
in the tree, and exits `70`.

**It is deliberately not the changeset format.** A changeset describes file
operations; a batch declares intents. Feeding a changeset back in would mean
"apply exactly these file edits", bypassing the readers that derive them — and
deriving the edits rather than being told them is where frx's value lives. The
appealing symmetry of "plan out, plan in" was examined and withdrawn.

### Interactive wizard

```bash
frx new        # or: frx i
```

Pick an artifact, answer a few prompts; the wizard echoes the equivalent
flag-driven command first, so it doubles as a tutor. What it asks is read off
the command it builds — the `--kind` menus, a widget's folder after its kind
(the kind's usual home offered first), a model's `--serializable` — and the line
it runs gets `.frxrc` like one you typed. A default you accept is left off that
line, so `.frxrc`'s `substateKind` still applies; a folder is checked by
`add-widget`'s own rule, asking again with the reason; and with `"buildRunner":
true` there it does not ask about codegen — the project has answered, and a
typed `--no-build-runner` is how to overrule it.

---

## Edit existing

### Add a field to a state

```bash
frx add-field my_profile nickname:String?              # nullable field
frx add-field my_profile count:int --default 0         # non-nullable → needs a @Default
frx add-field my_profile tags:'IList<String>' --default 'IListConst([])'
frx add-field my_profile email:String? --action -b     # also scaffold SetEmailAction
frx add-field my_profile lockedAt:DateTime? --doc 'When sign-in opens again; null when it is open.'
```

The field is spliced into the `@freezed` factory via AST. A non-nullable type
requires `--default` (a state is constructed with no args). `IList`/`IMap`/`ISet`
types auto-import `fast_immutable_collections`. `--action` scaffolds a
`Set<Field>Action` (never clobbers an existing one) whose payload is `value`, as
every setter's is. `--doc` writes the comment above the field and above its
getter, wrapped to 80 columns; retyping with `--force` keeps the comment that is
there unless a new one is given. What it skips or leaves undone is a `⚠` line, and a `--json`
warning.

### Add a computed selector

```bash
frx add-selector my_profile fullName --type String
frx add-selector session isSignedIn --type bool --expr '_state.session.token != null'
```

Adds a getter to the substate's `Select<Pascal>` block. `--expr` defaults to
reading the state field of the same name, and `--doc` puts a comment above it. No
codegen — selectors are hand code. It takes one expression: a selector with
parameters or a body of its own is written by hand, in `selectors.dart`.

### Rename & remove

```bash
frx rename my_profile account                    # preview only
frx rename my_profile account --apply -b         # move files + rewrite every reference
frx rename login sign_in --kind page --apply     # force the kind when a name is ambiguous

frx remove my_profile                            # preview only
frx remove my_profile --apply -b                 # delete files + unwire
frx remove intro --kind page --apply

frx remove ArchiveTask --apply                   # an action; the kind is auto-detected — a waiting
                                                 # one takes its isWaiting getter and import with it
frx remove Reset --state tasks --apply           # ...unless the name is used under two substates
frx remove TaskTile --kind widget --apply        # the widget file
frx remove Task --kind model --apply             # model/enum + its .freezed.dart and .g.dart
frx remove Sync --kind service --apply           # the service folder and its dispatcher
frx remove value --kind field --state boot --apply   # a field, its getter and its setter
frx remove SelectTheme.mode --kind selector --apply  # one getter on the facade
```

`remove` takes nine kinds, resolved three ways. A **substate** and a **page**
are found by what the project declares — an `AppState` field, an `AppRouter`
route — and removing one is mostly unwiring. An **action**, **model** (or enum),
**widget**, **connector** and **service** are file sets found on disk, because
the `add-*` that wrote them wired nothing central — with one exception: a
waiting action's `isWaiting` getter on the facade, which `remove` takes out
along with the import it needed. A getter another facade member still reads
is kept and named; the sibling is somebody's own code.

For those five the point is the *set*, which is what `rm` gets wrong: a
service's dispatcher sits beside it, and a model leaves `.freezed.dart` /
`.g.dart` siblings that are `part of` a file that no longer exists — so the
package stops compiling on files nobody deleted.

A **field** and a **selector** are the third way, and the kinds `rm` cannot even
attempt: each is a declaration inside a file that stays, with more wired to it
elsewhere. Both are asked for rather than detected —
`--kind field` / `--kind selector` every time — because each is spelled in camel
case like a substate's own field, and detecting one would put `--kind page`
between you and a page whose name it happens to share.

A field is addressed by slice and name, with `--state` unless exactly one slice
has a field of that name. It takes the factory parameter, the `Select…` getter
(and the accessors derived from it), the `Set<Field>Action`, and an import
nothing else needs. It **refuses** when a member still reads the field — a
computed getter on the state class, a hand-written selector — because that is
somebody's code, and removing the field under it would not compile.

A selector, the inverse of `add-selector`, is addressed as `graph` and `doctor`
print it — `selector:SelectTheme.mode`, `SelectTheme.mode` — or as `mode --state
theme`.

`--kind` is otherwise only needed when a name matches more than one kind;
`--state` also disambiguates an action name used under more than one substate.
Two refusals are deliberate: a page's connector cannot be removed on its own (it
would leave the route pointing at nothing — remove the page), and an ambiguous
name is never guessed at (`64`, naming the `--kind` or `--state` that picks
one). What `remove` does **not** do is rewrite the code that used the artifact
— that is somebody's code — but it names it: every file left importing a
deleted file, naming a class that goes, or reading a member or a slot that goes
(through the slot, a facade built on the spot as `SelectLogIn(state).email`, a
local in the slice's own actions, or an accessor derived from a removed getter,
like a table's `byId`) is a `⚠` warning in the preview and in `--json`, marked
as what will not compile. A theme extension and a retrofit client have no kind
yet.

Both preview by default and only touch disk with `--apply`. `rename` moves the
files, rewrites the classes, and updates every wiring reference (`AppState`,
selectors, `AutoRoute`, imports, auth guard). Identifiers move off the parse
tree, so a name inside a persistence key survives untouched; the strings that
*do* move are the three a rename owns — a page's derived route path, the
placeholder its scaffold wrote, and the change log's label. It reads only the
packages that can see the artifact — the ones declaring it and every package
whose pubspec depends on one of them — so an `http_client` endpoint `'/home'` is
not a page's route path to rewrite. Add `--diff` to see the exact change:

```bash
frx rename my_profile account --diff             # unified diff of every rewrite
frx add-field my_profile nickname:String? --diff --dry-run
```

---

## Inspect

```bash
frx list-substates                # human table
frx list-substates --json         # {substates:[{field,type,file}]}
frx list-routes --json            # {routes:[{route,path,connector}]}

frx which LogInState              # → substate  log_in (from the State suffix)
frx which HomeRoute --json        # → {"kind":"page","name":"home","suffix":"Route",…}
frx which SelectForgotPassword    # → substate  forgot_password (from the Select prefix)

frx doctor                        # audit: wiring drift, orphans, missing generated parts
frx doctor --fix                  # repair: codegen (or hand it to a live watch), dead substate
                                  # folders, docs/flows, .claude/skills — no preview
frx doctor --json                 # {findings:[{severity,message,file,fix,rule,line?,column?}]}
frx check <file>…                 # the wiring of these files alone; silent, exit 0, when it is whole
```

`which` maps a generated class / route / field / folder back to its artifact
(and the canonical name to hand `rename`) — it powers the editor's F2 rename.
`doctor --json` tags each finding with the `fix` the extension's quick-fix can
apply (`build_runner` | `orphan` | `flow-docs` | `skills` | `null`) and, for a
placement finding, the `rule` id you silence it by.

The audit covers **wiring drift, ungenerated code, and placement conventions** —
things out of sync with each other, code that has not been generated, and code
that is wired, compiles, and sits in the wrong place. Plus three rules about
what the code *does*, because nothing else can see them: a `with` clause whose
`WaitingAction` cleanup never runs, a view-model whose equality leaves out a
field it holds, and an async reducer that returns a state older than the
store's.

| Finding | Fixable |
| --- | --- |
| This frx is not the version `.frxrc` pins — said first, and the `docs/flows/` and `.claude/skills/` checks are skipped | — |
| A substate in `AppState` with no state file — an emptied folder `AppState` still composes included | — |
| A substate's state file with no generated part | `build_runner` |
| A folder with a state file `AppState` composes neither by field name nor by type — wire it back, or `frx remove <x> --kind substate` | — |
| A folder `AppState` does not compose, with no state file and **nothing in it** but build_runner output, or nothing at all | `orphan` |
| The same, still holding files somebody wrote — what a removed substate left behind | — |
| A route with no connector, or a `@RoutePage` connector not registered | — |
| A `part` whose generated file is absent, in any of the codegen packages (`business`, `http_client`, `ui`, `app`, `models`) | `build_runner` |
| `docs/flows/` drifted from the sources (only when the folder exists) | `flow-docs` |
| A state field no getter on the facade reads — and a getter reading a field the state does not have, which is an error | — |
| The change log naming a substate `AppState` no longer composes, missing one it does, or printing a name other than the field it watches | — |
| More than one list in `store.dart` shaped like the change log, so frx will not guess which | — |
| A file frx read but the analyzer could only recover a tree from | — |
| An `import` or `export` of a project file that is not there — what a removal leaves behind | — |
| Two getters on one facade with the same body | — |
| `.claude/skills/` written by a different frx, or edited by hand | `skills` |
| A hook in `.claude/settings.json` naming a script that is not there | — |
| A NUL byte in a source file, which makes `grep` skip it as binary | — |
| **Placement:** a selector outside the facade, an action file outside its substate's `actions/`, an `@RoutePage()` class outside the connectors package, a view-model field left out of the equality it declares | — |
| `WaitingAction` placed before a mixin that ends the `after()` chain, an action overriding `before()`/`after()` without `super`, or a `WaitingAction` declaration that does not chain | — |
| An async reducer returning a state on a path with no `await` before it, or reading `state` in the same expression as an `await` | — |
| A `build_runner watch` that outlived the terminal or IDE that started it | — |

The last one is left out of `--json`. Every other finding is a function of the
file tree, which is why the editor re-audits on file events; one about a running
process appears and vanishes with no file changing, so the status chip would
keep showing it long after it stopped being true.

#### The folder a substate leaves behind

**The state file is the only evidence that a folder under `redux/` is a
substate**, and both readers keyed on it: the orphan check skipped a folder that
had none, and `remove` declines to delete one, so a forced `--kind substate`
cannot take a sibling like `common/` with it. Delete a state model by hand and
the folder became unreportable and undeletable at once. The two carcass rows
close that hole, riding the scan that already walks those directories — a bare
`find -type d -empty` cannot say *which* empty folder is an artifact.

**A fix only when there is nothing to lose.** `--fix` removes a folder only
when `AppState` reaches it neither by field name nor by state type, and it
holds nothing, or only build_runner output no source will regenerate. One that
still holds a file somebody wrote is reported with the file named and left
alone — deleting what somebody left there is their decision — and so is one
holding a state file, dead or merely unwired: `frx remove` deletes it with a
preview. A folder `AppState` still composes is live wiring whatever is left in
it; its missing state file is the error above, with no fix. Each remedy runs on
its own, so one that refuses skips neither the rest nor the re-check, and a
part whose build went to a live watch re-checks as pending — a warning — since
the watch has not rebuilt it yet. The fixable one is the audit's only
finding with **no file to anchor on**, so it reaches you through the report and
`--fix`, not through a lightbulb. Git tracks no empty directory, so it never
reaches CI; it is still a fact about the file tree, so it stays in `--json`.

#### A field and its getter

A field `add-field` wrote and one typed into the state file by hand compile
alike, but only the first has a getter in `selectors.dart`, and a connector
reads through nothing else. So the two files are compared: a field no getter
reads is a warning naming the `add-selector` that completes it, and a getter
reading a field that is gone is an error naming the `remove --kind selector`.
A slice the facade passes on whole — `rowsOf(_state.table)` — is followed as far
as the parameters of its type reach; one it returns whole is left alone. Leaving
a field out of the facade on purpose is what `field-without-getter` turns off.

#### `check`, and the hook that runs it

`frx check <file>…` asks the same of single files: a state file, the facade,
`app_state.dart`, `store.dart`, the router, a connector. It reads the few files
those are wired to rather than the project, so it answers in about a tenth of a
second, prints nothing and exits `0` when the wiring is whole, and prints the
findings and exits `1` when it is not. A file frx wires nothing into is always
whole. Code that has not been generated yet is left to `doctor`: after an edit
it never has been.

A new project ships `.claude/hooks/check-wiring.sh`, which runs it after an
agent's write. It judges the result and not the edit, so a comment above a field
or a reordering passes in silence, whether it came from an editing tool or from
the shell, and a half-made field is handed back with the command that completes
it. It needs an frx that has `check`; with an older one, or none, it says so and
blocks nothing.

**Coming from `guard-wired-files.sh`**, which refused every edit to a state file:
a project made before this keeps it until it is replaced. Copy the new script
from this repository's `.claude/hooks/`, and in `.claude/settings.json` move the
entry from `PreToolUse` to `PostToolUse` and name the new script in it.

#### An async reducer and the state it returns

async_redux applies what an async reducer returns the moment its future
completes, provided it awaited something. One that returns with no `await`
behind it returns a future already complete, whose listener runs a microtask
later — and a write that lands in between is put back, with no error anywhere.
`state.copyWith(rows: await load())` loses writes too: `state` is read before
the wait. `doctor` reads the paths a reducer can take and reports a returned
state with no `await` before it on one of them. `await microtask;` on the first
line settles it; so does dropping `async` from a reducer that awaits nothing.
Only what is a state on sight is judged — `state`, its `copyWith`, a local
holding one, a method of the class returning one.

#### Placement findings

Nothing else catches these: the rest of the audit checks *drift* — two things
out of sync — and the Dart analyzer knows Dart, not this architecture.

**Warnings, never errors, and silenceable per rule.** False positives are
guaranteed by construction rather than by accident: this template is cloned and
diverged from on purpose, and a check that can be wrong about someone else's
project must not fail their build. Each rule is turned off on its own in
[`.frxrc`](#project-defaults--frxrc):

```json
{ "placement": { "selector-outside-facade": false } }
```

| Rule id | Reports |
| --- | --- |
| `selector-outside-facade` | a `Select…` extension type implementing `Selector`, or an `extension … on Select`, declared anywhere but `business/lib/redux/selectors.dart` |
| `action-outside-actions-dir` | a `*_action.dart` under `business/lib/` that is not at `redux/<substate>/actions/` |
| `connector-outside-connectors` | an `@RoutePage()` class outside `app/lib/connectors/` |
| `field-outside-equality` | a view-model value field missing from its `super(equals: […])` — a rebuild that never reaches the widget |
| `field-without-getter` | a state field no getter in `selectors.dart` reads |
| `stale-reducer-state` | an async reducer returning a state on a path with no `await` before it, or reading `state` in the same expression as an `await` |

**No automatic fix.** A placement fix is a move, or a field added to an
equality, and a deliberate divergence is exactly the false positive being
accepted — an automatic fix would "fix" somebody's decision.

### Diagram a use case

```bash
frx flow log_in                   # mermaid sequenceDiagram on stdout
frx flow log_in --doc             # the page's markdown document (the VSCode Flow view shows it)
frx flow log_in --json            # the raw model
```

`flow` answers *"what actually happens when the user taps this?"* by reading the
page's connector: every view-model callback, what it dispatches (and how —
`dispatchSync` vs an awaited `dispatchAndWait`), what those actions do to the
state, and where the flow navigates — with the arguments the route was handed:
on `/item/:id`, `ItemRoute(id: id)` is the half that says *which* item. It
follows the connector's imports into the action files to pick up their mixins,
async-ness, the `copyWith` field they write, and whether they can throw a
`UserException`.

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant UI as RegistrationPage
    participant VM as RegistrationPageConnector
    participant A4 as RegistrationAction
    participant ST as AppState
    participant NAV as Router
    User->>UI: onPressedRegister
    UI->>VM: onPressedRegister()
    VM->>+A4: dispatchAndWait
    Note over A4: WaitingAction · async
    A4->>ST: copyWith(registration)
    A4--xVM: UserException
    A4-->>-VM: ActionStatus
    alt status.isCompletedOk
        VM->>NAV: GoAction.pop
    end
```

Derived from the AST, it describes the code as written — it can't drift the way
a hand-drawn diagram does. The extension opens it in VSCode's markdown preview,
which renders mermaid natively (see [`vscode/`](vscode/)).

### Map the navigation

```bash
frx flow --routes                 # mermaid flowchart of every screen on stdout
frx flow --routes --json          # {pages, edges, entryPoints}
```

`--routes` zooms out from one page to the whole app: every route the router
registers — nested tab children included — and every hop between them, collected
from the `GoAction` dispatches in each connector *and* in the reducers those
connectors reach. A hop dispatched from an action is the one a hand-drawn map
always misses.

```mermaid
flowchart LR
    subgraph frxPublic["reachable logged out"]
        logIn["LogInPage · /login"]
        registration["RegistrationPage · /registration"]
        forgotPassword["ForgotPasswordPage · /forgot-password"]
        resetPassword["ResetPasswordPage · /reset-password"]
    end
    splash(["SplashPage · /splash"])
    home["HomePage · /home"]
    frxBack(["◀ back"])

    logIn -->|"onPressedForgotPassword"| forgotPassword
    logIn -->|"onPressedRegister"| registration
    registration -.->|"onPressedRegister [status.isCompletedOk]"| logIn
    registration -.->|"onPressedBackToLogin"| logIn
    forgotPassword -.->|"onPressedBackToLogin"| logIn
    resetPassword -.->|"onPressedBackToLogin"| frxBack

    classDef frxEntry stroke-dasharray: 5 3
    class logIn,resetPassword,home frxEntry
```

Reading it: a solid arrow is a `push`, a thick one replaces the stack. Dashed is
a `pop` — drawn back to the screen that pushed it when exactly one does, and out
to `◀ back` when that would be a guess. The stadium is `initial: true`, the
subgraph is the guard's `_authArea` (what you can see logged out), and a dashed
border means nothing pushes that screen: you arrive by path, deep link or a
guard redirect. `⚡` marks a hop dispatched from a reducer. A tab shell and its
children are drawn as one region (`subgraph … · tabs`): without the box a tab
child reads as another top-level screen you can push to.

### Export the diagrams — docs that can't rot

```bash
frx flow --md                     # write docs/flows/ (index + one file per page)
frx flow --md --check             # verify it's current; exit 1 if not (CI)
```

`--md` writes an index with the navigation map and a table of every screen, plus
one file per page holding its sequence diagram and use-case table — all in
mermaid, which GitHub renders natively. A page with more lanes than one picture
can hold is drawn as one diagram per interaction, each with only the lanes it
touches; `--doc` prints the same document for one page.

Once `docs/flows/` exists, **frx keeps it fresh itself**: every command that
writes regenerates it as part of its post-write stage, the way it runs `dart
format`. Leaving it stale would mean reporting drift frx itself caused. `frx
doctor` is the safety net for the drift frx *cannot* observe — a connector
edited by hand — and `doctor --fix` regenerates. The export is a pure function
of the sources, so `--check` is a real gate in CI. All of it is opt-in: creating
the directory is what turns it on.

frx owns only what it stamps: every generated file carries a marker comment, and
only marked files are ever rewritten or deleted. A note you drop in
`docs/flows/` yourself is left alone.

### The whole app as one graph

```bash
frx graph                         # every node and edge + what frx could not resolve
frx graph --json                  # {nodes, edges, unresolved, orphans, focus?}
frx graph --focus substate:session --depth 2
frx graph --focus SessionState -d inbound    # what breaks if I touch this
frx graph --focus session.token -d inbound   # …if I touch this one field
```

`frx flow` answers *what does this page do*, `--routes` answers *how do the
screens connect*. Neither answers **who can change `session.token`** — that
crosses every reader at once. `graph` joins them into one object, and these
node kinds, edge kinds and the pairs they join are its whole schema:

```mermaid
flowchart LR
    page["page"]
    consumer["consumer"]
    service["service"]
    action["action"]
    selector["selector"]
    substate["substate"]
    persistor["persistor"]
    field(["field"])

    page & consumer & service & action -->|dispatches| action
    action -->|writes| substate
    persistor -->|restores| substate
    selector & action & page & consumer & service & persistor -->|reads| substate
    selector -->|waitsFor| action
    page & consumer & service & action & selector -->|uses| selector
    page -->|navigates| page
    page & consumer -->|builds| consumer & service
    substate -.- field
```

| edge | from → to | is |
| --- | --- | --- |
| `dispatches` | page, consumer, service, action → action | `dispatch(…)`, `dispatchAndWait(…)` and the rest, of an action class |
| `writes` | action → substate | an action's `copyWith` — `via` names the field, `session.token` |
| `restores` | persistor → substate | the persistor rebuilding a substate on boot, without an action |
| `reads` | selector, action, page, consumer, service, persistor → substate | a selector's body, or a direct `state.…` read — `via` names the field, or the slice when all of it is read |
| `waitsFor` | selector → action | `isWaitingForType<X>()` |
| `uses` | page, consumer, service, action, selector → selector | a selector called — the only edge into one |
| `navigates` | page → page | `GoAction.push`/`pop` |
| `builds` | page, consumer → consumer, service | a file constructing a connector or a service dispatcher |

A `field` is never among the nodes: it is the `via` of the edges into its
substate, and a kind only so the orphan list can name one (`field:setup.agentErrorOn`).

A node id is `<kind>:<name>`: `substate:session`,
`action:logIn.SetEmailAction`, `page:logIn`, `selector:SelectLogIn.isWaiting`,
`service:ConnectivityDispatcher`, `persistor:AppPersistor`, `consumer:AppConnector`.
Actions and selectors are qualified with the owning substate, because a class
name is not unique — this template ships three `SetEmailAction`s — and carry it
as a `substate` field too, so a consumer can group without parsing ids. A
selector's owner is the `Select<Pascal>` type it is declared on, not what its
body reads. A node carries its file, so it is something you can open — all but
a framework slice like `substate:wait` and a placeholder for something frx saw
referenced but could not find (`"resolved": false`, with its gap in
`unresolved`).

`frx flow --json` keeps bare names: a page resolves each region's dispatches
through that region's own imports, where they *are* unambiguous, and a spelling
that means a different action in another region gets a key of its own —
`SetEmailAction (SignupRegion)`, named on the step as `action`. An edge frx
deduced rather than read says so, `"inferred": true`, in the graph and on the
route map alike: a `pop` drawn back to its only pusher, a dispatch matched to an
action by class name alone because no import said which file, and the hop such
an action makes. `flow` marks the same match — `inferred` on the action in
`--json`, `matched by name` in the diagram, `≈` in the doc table.

**Two sections say what frx could not read, and they matter more than the
edges.** Parse-only means frx sometimes cannot follow a reference, and a missing
edge is indistinguishable from a relation that does not exist — so a reader
seeing only edges concludes the wrong thing, confidently. `unresolved` names
each gap by kind: a dispatch not pinned to an action class, a `pop` with no
single pusher, a route with no connector file, an action under a folder
`AppState` does not compose, an `isWaitingForType` naming no single action, a
selector body frx could follow in no way, a selector declared outside the
facade, a file the analyzer could only recover a tree from. `orphans` lists what
frx found no use of: actions with no dispatcher, connectors and dispatchers with
no construction, [selectors and fields with no reader](#what-the-graph-found-no-use-of).

`service`, `persistor` and `consumer` are there because none of them is a
screen, and walking connectors alone misses all three. A dispatcher holds the
store and calls `_store.dispatch(...)`; the persistor changes state without
dispatching at all, rebuilding substates in `readState()`; a `consumer` is a
`StoreConnector` no route registers — the one `MaterialApp.builder` wraps
everything in. Without them, *who can change `session.token`* is answered with
one action, confidently and incompletely.

**Every action class is a node, not every action file.** A file under
`actions/` often holds what its action dispatches on the way — a private
`_ProbeStarted` beside `ProbeEmbedSpeedAction` — and each class is read on its
own: its mixins, `isAsync`, writes and cascades. A dispatch finds it through an
import, the declaring file, or a named or `const` constructor
(`RefreshAction.forOperator()` is `RefreshAction`). A private step's id is
qualified by the file's main action, `action:setup.InstallSkillsAction._AgentWorking`,
since two files may each declare a `_Started`. A class that neither extends
something ending in `Action` nor is named `…Action` is a helper.

**A `reads` edge is drawn for a direct read, too** — `state.console.projectId`
in a reducer, `store.state.session` in an `onInit`, a connector callback that
never went through the facade. Found by shape (a receiver spelled `state` or
`_state`, bare, as a property or a call, followed by something `AppState`
composes) across `app/` and `business/`; `ui` has no store to reach. Without it
"what breaks if I touch `console.seq`" missed the reducer reading it.

**`builds` follows one function call.** A connector shown as a dialog is
constructed once, in the `openSettings(context)` its own file declares, and
every screen that opens it calls that — so a file that calls such a function
builds the connector, as does `HelpConnector.show(context)`. A service
dispatcher is built the same way, once, where the app wires its services; one
nothing constructs is dead with every action only it dispatches.

**`--focus` takes what you have in front of you** (`--help` lists the forms).
Substates and pages resolve the way `frx which` does; everything else matches on
its node name, and an ambiguous name is answered with the candidates rather than
a guess.

#### `--focus session.token` — one field, not the slice

A slice with fifty fields is a hub: an inbound walk from it is the whole app —
measured, 106 of 234 nodes for one `console`. Focused on a field, the edges *at*
the slice are kept when their `via` names that field or the whole slice (a flat
`copyWith(console: …)` and the persistor's restore change every field), and the
walk goes on from what is left: 26 nodes, among them the one reducer that reads
`console.seq` directly and a selector with no reader. A field the state class
does not have is refused with the ones it has — answered anyway, a typo would
read as "only the persistor". Each substate node carries its `fields` for this.

#### `--direction inbound` — what breaks if I touch this

```bash
frx graph --focus substate:session -d inbound
```

Inbound follows the edges pointing *at* the focus: the selectors that read it,
the composites that read those, the connectors that read them, the actions that
write it. Text search finds occurrences and cannot say that changing a session
token reaches a selector, then a composite selector, then the auth guard; the
type analyzer knows Dart's types, not Redux semantics.

**Direction is load-bearing.** The persistor and the top-level connector are
**hubs** — the persistor touches every substate — so an undirected walk that
turns around inside one comes back out somewhere unrelated: focusing one
substate at `--depth 2` reaches two others purely through it. `--direction
both` is the default.

**Depth is honest about itself.** An inbound walk is **unbounded** by default,
because an impact answer is read as exhaustive; `--depth all` says the same for
the other directions. A bound that actually cut the walk short is stated — `⚠
stopped at depth 1 — there is more beyond it`, or `focus.truncated` in the JSON
— because a truncated dependency list otherwise looks exactly like a short one.

A focused view's `unresolved` list is the focused subgraph's only: each gap
carries the `owner` whose reading hit it, `file:<path>` for a gap that belongs
to a whole file, which a focus drops rather than blaming whatever node was near.

### What the graph found no use of

**A place to look, not a list to delete.** The graph reads source text, not
types, so a use written in a shape it does not follow is one it does not see: an
action held in a variable or passed as an argument, a named constructor
(`SaveAction.draft(…)`), a base class only its subclasses name, a connector
picked in a `switch`, a getter read by its short name inside its own type or
through `?.`. On a real project 28 of the 29 names listed were live. Search for a
name before removing it.

```bash
frx graph                         # the last section lists them with the reason
frx graph --json                  # orphans:[{node, why}]
frx graph --fail-on-orphans       # exit 1 when the list is not empty — a CI gate
```

`--fail-on-orphans` holds a project whose list is empty to keeping it so, which
is what this repository's CI does with the template. Where live code is on the
list, the flag fails on it. `doctor` does not report the list at all:
`add-action -k waiting` writes an `isWaiting` getter nothing reads yet, and a
check that fired on frx's own output would be noise.

`uses` is the only edge that points *into* a selector. Reachability, not
incoming count: a selector read only by another one with no reader is listed
too, since counting callers would report the whole chain as used:

```text
? 4 artifact(s) with no use found. frx reads text, not types, and misses some:
  search for the name before removing one.
  action:session.SetTokenAction            no dispatcher found
  selector:SelectComposites.canEnterApp    no reader found
  selector:SelectSession.isAvailable       read only by selectors with no reader found
  field:setup.agentErrorOn                 written, no reader found
```

**A field, too.** A selector on the list is about the *getter*; the field behind
it counts as read when something that is not itself on the list reads it, or when
anything reads the whole slice (`state.session` handed on is a read of every
field). The persistor's reads do not count — it saves the slice rather than uses
it. So `SelectConsole.seq` can be listed with no `field:console.seq` beside it.
The editor's tree marks a slice's fields the same way.

A selector call is a plain getter — no dispatch, no annotation to key on — so it
is found by shape in the AST, across **every** file of `app/`, `business/` and
`ui/`, which drops the mentions text search counts: one in a comment, one in a
string. What counts is where the receiver sits in its chain: `logIn.email`
heads it (a class mixing in `Selectors`), `context.state.select.logIn.email`
sits behind the facade hop; `vm.logIn.email` and `_state.logIn.email` are a
view-model field and the substate behind the selector. `this` is transparent.

Where the rule has to guess it guesses **used**: a bare composite name can
collide with a local of the same name, which costs a missed cleanup, while the
opposite error invites someone to delete working code. And an unread selector is
reported as a fact rather than a defect — in a template it can be API offered to
whoever builds on it — which is why `doctor` stays quiet and the editor's tree
just marks the row.

---

## Workflow

### Watch codegen

```bash
frx watch                                  # dart run build_runner watch --workspace …
frx watch --package business               # narrow to one package (smaller builder graph)
frx watch --print                          # show the command without running it
```

**Stopping it.** Ctrl-C lets build_runner finish the cycle it is in and exit; a
second Ctrl-C kills the watch and exits `130` — the way out of a wedged one,
during a stop as before it. A `SIGTERM` or a closed terminal stops it once,
however often it arrives — a second `SIGINT` would turn build_runner's drain
into a hard exit, so one after a Ctrl-C only waits out the drain that Ctrl-C
started — and a drain that takes longer than ten seconds is killed. On Windows
the whole process tree goes with it, the build script under the launcher
included.

**Every other command stands down around a running watch.** A second
build_runner asks the incumbent to exit ("Exiting as requested by another
build_runner process"), so `-b` hands the build over instead of taking it, and
the copy-paste hint arrives as a fallback rather than an instruction — following
it is what stops the watch. `doctor --fix` hands its build over the same way:
the command reached for when something looks stale no longer stops the watch
that was about to regenerate it.

A watch whose terminal or IDE died is ignored for that purpose and reported by
`doctor` instead: it regenerates nothing, so standing down for it would leave
stale code behind a message saying it was handled.

**How a dead one is told from a live one:** by asking whether the parent is still
in the watch's session, not whether the parent is pid 1. A shell — or an IDE's
spawned process — and everything it starts share a session, so a live watch's
parent is in its session by construction, while a reaper is its own session
leader. The pid-1 test was wrong on any machine with a **subreaper** between the
process and init, which is the normal arrangement under `systemd --user`: an
orphan is reparented to the user manager, whose pid is not 1, and there the two
answers swapped — a dead watch read as live and the orphan stopped being
reported.

### Shell completions

The one-line installer wires these in for you — a `# frx completions` line in
the profile it also put `PATH` into (zsh, bash), or `~/.config/fish/completions/frx.fish`
(fish); `--no-modify-path` leaves both alone. By hand:

```bash
# bash — add to ~/.bashrc:
source <(frx completions bash)
# zsh — add to ~/.zshrc, after `autoload -Uz compinit && compinit`:
source <(frx completions zsh)
# fish — save to ~/.config/fish/completions/frx.fish:
frx completions fish > ~/.config/fish/completions/frx.fish
```

Completes commands, a command's flags, `--kind` values, and each positional as
what its command declares it to be — resolved live by a hidden `frx __complete`,
so it can't drift from the CLI. A substate argument (`add-field`, `-s`) offers
the substates; `add-nav`'s two and `flow`'s page offer the routes; `add-package`
offers the packages; a name `remove`, `rename` or `which` looks up offers any
artifact; and a name about to be written (`add-action <name>`) offers nothing.

zsh completes only once its completion system is loaded (`compinit`), which a
stock macOS zsh never does. Without it the script registers nothing and says
nothing — no `command not found: compdef` at every new shell; add the
`compinit` line above it to get completions.

---

## Project defaults — `.frxrc`

Drop a `.frxrc` JSON at the repo root to set the house style once:

```json
{
  "frx": "0.4.0",
  "buildRunner": true,
  "format": true,
  "substateKind": "table",
  "placement": { "selector-outside-facade": false }
}
```

Each flag's value is applied only when the command accepts that flag and you didn't
pass it — **an explicit CLI flag always wins** — and to every command frx runs,
each intent of a `batch` and the line `new` builds included. Either spelling
counts as passing it, so `--no-build-runner` beats `"buildRunner": true` as `-b`
beats `false`. `false` writes the flag's negation (`"format": false` is
`--no-format`, `"buildRunner": false` is `--no-build-runner`). With `--root`
given more than once, `.frxrc` is read from the last, the one the command
uses. A malformed `.frxrc` is warned about and ignored (it can never break the
CLI).

Two keys are not flags, and the audit reads them itself. `placement` is a
per-rule opt-out for the [placement findings](#placement-findings); a rule not
named there is on.

`frx` is the version the project is kept with. `docs/flows/` and
`.claude/skills/` are written the way one version words them, so two machines
with two versions each find the other's files stale and rewrite them. Under a
version other than the pinned one `doctor` says so first, exits 1 and leaves
those files unjudged, and a write leaves `docs/flows/` alone. To move a project:
upgrade, change the pin, `frx doctor --fix`. The version is matched exactly; with
no `frx` key nothing is checked.
