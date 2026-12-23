# FRX — VSCode extension

An editor wrapper around the
[`frx`](https://github.com/pro100andrey/flutter_redux_templates/tree/main/tools)
scaffolding CLI:

- **Every capability by name in the Command Palette** — type `FRX:` and the whole
  inventory is there, searchable and bindable to a key.
- A status-bar **`frx`** item (monorepo only) that opens an **action overlay**:
  the same inventory, grouped, with the live `build_runner watch` state its icon
  also shows. One click, everything in one place.
- An **FRX panel** in the activity bar: the app's slices of state and its
  screens, read live from one `frx graph --json`, and under them the project's
  health. Click a row to open its source; `+` adds under it.
- **`frx doctor` findings in the Problems panel** — wiring drift, stale codegen
  and misplaced declarations show up as squiggles, refreshed after every
  scaffold/removal.
- **Right-click a Dart symbol → FRX: Rename…** renames that artifact, resolving
  what is under the cursor rather than asking which one you meant.

The CLI does the real work (file generation + AST wiring). This extension adds
the affordances a terminal can't: it resolves the CLI even when VSCode has no
shell PATH, prompts before overwriting, opens the new file, and decides once,
before the run, whether the CLI's own build runs — `-b` or `--no-build-runner`,
and never `-b` while the watch is on.

---

## Install the frx CLI

The extension is a front end; the binary is what edits your code. One line, no
Dart SDK needed — it downloads the release for your platform, checks it against
the release's `checksums.txt`, and puts it in `~/.frx/bin`
(`%LOCALAPPDATA%\frx\bin` on Windows):

```bash
# macOS · Linux
curl -fsSL https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.sh | sh
```

```powershell
# Windows
irm https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.ps1 | iex
```

**The `PATH` edit is for your terminal, not for this extension.** The extension
looks for the *file* in both install directories regardless of what `PATH` says —
which is the point, because a Dock- or Start-menu-launched editor never sees your
shell's `PATH` (see [How it runs the CLI](#how-it-runs-the-cli)).

Other ways in: download an archive from
[Releases](https://github.com/pro100andrey/flutter_redux_templates/releases),
`dart install .` in `tools/` from a checkout, or point `frx.path` at a binary you
put wherever you like. And with none of them, the extension still works from a
clone by running the CLI from source — correct, but seconds per call instead of
milliseconds.

**Without a project** the extension stays out of the way: everything is gated on
`frx.isMonorepo`, so in an unrelated repository there is no tree, no status bar
item and no commands. `frx create <name>` writes a project that satisfies it.

---

## Features

### Add Substate

**`FRX: Add Substate…`** — the `+` on **State** in the panel, the Command
Palette or the action overlay. One window: type the name, press Enter. The kinds
stand under it, the first one chosen:

- `value` — a single nullable `value` field + `SetValueAction`.
- `search` — a `query` string + `IList<int> view` + `SetQueryAction`.
- `table` — a byId `IMap` table + `view` + `Add…` / `Retrieve…` actions.

The CLI composes it into `AppState`: import, factory field, `initial()` entry.

### Add Page

**`FRX: Add Page…`** — the `+` on **Screens**, the palette or the overlay. One
window again: the name, and **Protected** (the default) or **Public** — reachable
while logged out, so the route joins the auth guard's `_authArea` (`--public`).

The CLI writes the page (`ui`) and its `@RoutePage()` connector (`app`), and puts
the connector import and an `AutoRoute(...)` entry into `AppRouter`.

### The FRX panel

An icon of its own in the activity bar (monorepo only), with two sections.

#### App

```text
State  8                                    +
├─ logIn                 3 actions          + map
│  ├─ ⚡ logInWithEmail   async · WaitingAction · throws
│  ├─ ⚡ setEmail
│  ├─ ▫ email            read by logIn, logInWithEmail
│  └─ ƒ isWaiting        read by logIn
└─ session               1 action
   ├─ ⚡ setToken         no dispatcher found
   ├─ ▫ token            read by 3
   └─ ▫ locale           written, no reader found
Screens  6                                  +
├─ splash                /splash · initial
└─ logIn                 /login · public    map
   ├─ → registration     /registration
   └─ ⚡ 5 actions        logIn, theme, language
```

- **State** — the slices composed into `AppState`. A slice expands into its
  actions, its fields, and what its selectors compute. async_redux's own `wait`
  is not listed: frx has no file for it, and nothing of ours is under it.
- **Screens** — the pages `AppRouter` registers, by the name every command takes.
  A screen expands into the screens it opens and the actions it dispatches.

Click a row to open its source. A row says the short name — `setEmail`, not
`SetEmailAction`, because its icon already says "action"; the class and the file
are in the tooltip. A row whose file has errors or is changed is marked as the
Explorer marks it.

**What a row offers.** `+` on a group or a slice creates under it; **Map**, on a
slice or a screen, opens the [Map](#map--the-structural-picture) with that row
pinned. The rest is on the right button — field, selector, navigation, flow,
rename, and **Remove…** last and apart — where a stray click does not land. Each
acts on the project the panel shows, whichever editor is active: with a file of
a second project open, **Remove…** on a row removes this project's artifact, not
a namesake in the other.

The title bar has the same `+` for everything that can be added, the Map, and
collapse; the navigation map and refresh are behind its `…`.

**An action** says how it runs — `async`, its async_redux mixins, whether it can
throw a `UserException`. A private step declared beside the action that
dispatches it is titled by that action — `installSkills._AgentWorking` —
because two files in one slice can each declare an `_AgentWorking`. Clicking one
in a file that holds several lands on its class.

**A field** and the selector that hands it over are one row, with who reads it:
by name while there are one or two, then how many. **A computed selector** has a
row of its own, and clicking it lands on the getter: every selector in the app
shares one `selectors.dart`.

A field nothing reads says **`written, no reader found`** (or `no reader found`);
`its selector: no reader found` means the field is read past its getter — a
reducer reads `state.session.token` directly.

**`no dispatcher found`** and **`no reader found`** mark an action frx found no
dispatcher for and a selector it found no reader for. The graph reads text, not
types, and misses some uses, so search for the name before removing it. Both are warning icons
rather than Problems entries on purpose: the caller may be the code you are
about to write, and in a template a selector can be API offered to whoever
builds on it — so `doctor` stays quiet, and an ambient tree shows it without
claiming a defect. A selector read only by another one with no reader is marked
too (`read only by selectors with no reader found`); see
[the CLI's notes](https://github.com/pro100andrey/flutter_redux_templates/blob/main/tools/README.md#what-the-graph-found-no-use-of) for how that is
worked out and where it deliberately guesses "used".

#### Health

What is wrong with the project, and what is running for it, in words. The number
of problems is on the panel's icon, so it is seen with the panel shut.

- **Wiring** and **Generated code** — the last `frx doctor`: `no problems`, or
  how many, each under it with a click to where it is. The wand runs `doctor
  --fix`.
- **Watch** — `build_runner watch`: off, generating, or stopped by itself, with
  the button that starts or stops it. Click for its output.
- **build_runner** — whether a change that needs generated code also generates
  it. Click to change the answer; see
  [build_runner](#build_runner-one-decision-before-the-run).

#### Where the rows come from

The view draws from **one `frx graph --json` per session** — the read the
[Map](#map--the-structural-picture) and the pickers share, carrying the rows two
`list-*` calls used to plus what each substate owns and the facts a flat list
drops. The session reads it again after every add/remove, on external edits to
any package's `lib/` the graph reads — the persistor, the pages and widgets in
`ui`, consumers anywhere in `app` (file-watcher, debounced) — when `frx.path`
changes, or on the title-bar ↻, and whatever draws from it redraws when the
answer differs from the last one; expanding
rows costs nothing. A read that failed is not kept as the answer: the next
thing that asks — the Map, a picker — reads again, so a window opened before
the CLI was installed recovers once it is.
The read happens at the change, not when the section is next opened: VS Code
asks only a visible, expanded section for its rows, so a section collapsed
while the last change landed used to run `frx graph` on the click that opened
it and show its rows a CLI run later.

### Picking an existing substate / page

When a command needs an **existing** substate (Add action / field / selector)
or artifact (Rename / Remove) and you didn't launch it from the panel or a lens
(which pre-fill the target), FRX shows a **type-to-filter quick pick** of what
actually exists, listed from the session's graph — no read of its own; a command
aimed at another project reads that one's. Start typing to filter; it falls back
to a free-text box when there is nothing to list.

Rename / Remove take either kind, so their picker is **grouped**:

```text
── Substates ──
  logIn            LogInState
  session          SessionState
── Pages ──
  logIn            /login
  splash           /splash
```

Picking from a group also tells FRX *which* kind you meant, so it passes
`--kind` and never has to re-ask when a substate and a page share a name.

### Remove

**FRX: Remove…** (overlay, palette, or the right button on a panel row) is the inverse of the
scaffolders: it previews the removal plan — files to delete, wiring to undo
(`AppState` field, selectors, `AutoRoute` entry, auth-area membership) — in the
same [plan document](#rename-f2) rename uses, and only applies it (CLI
`remove --apply`) after you press ✓ Apply on that tab. Ambiguous names (both a
substate and a page exist) prompt for which one. Whether code is generated is
decided just before that apply, the way every writing command decides it — see
[build_runner](#build_runner-one-decision-before-the-run) — and the CLI's `-b`
runs the build the change needs; one that fails is reported with the removal
that did happen. What the CLI warns about — the files a removal leaves naming
what it takes away, which will not compile — is listed in the plan, one per
line, before you decide.

### Rename (F2)

Press **F2** on a symbol that belongs to a substate or page — its state class
(`LogInState`), `Select…` selector, route (`HomeRoute`), connector
(`LogInPageConnector`), or the bare field/folder name — and FRX renames the
**whole artifact**: moves the files, rewrites the classes, and updates every
wiring reference (`AppState`, selectors, `AutoRoute`, imports) via `frx rename`.
Any other symbol falls through to the Dart extension's normal rename.

Which symbol maps to which artifact — and the canonical name handed to
`frx rename` — is resolved by the CLI (`frx which`), so the conventions aren't
re-encoded in the editor. **FRX: Rename…** (overlay, palette, a panel row, or
editor context menu) does the same thing with prompts, and is the reliable path
if F2 is claimed by another extension. Turn F2 off with `frx.editorRename`.

Invoked with no artifact named — from the palette or the editor context menu — it
**tries the cursor first**, through the same resolver, and only shows the artifact
picker when the symbol is not one of ours (or no Dart editor is open).

**Nothing is renamed sight-unseen.** Every path — F2 included — first runs the
rename as a preview (frx writes nothing without `--apply`), and the plan opens as
a **markdown document in the built-in preview, beside your code**:

```markdown
# Rename "theme" → "appTheme"

**2 files moved · 1 file deleted · 8 files edited**

| | file |
| --- | --- |
| move | `business/lib/redux/theme/models/theme_state.dart` → `…/app_theme_state.dart` |
| delete | `business/lib/redux/theme/models/theme_state.freezed.dart` |
| edit | `business/lib/redux/app_state.dart` |
```

Every path is a **monospace cell you can click into the file it names** (a move
links its source — its destination does not exist yet), and each edit brings its
unified diff along in a fenced `diff` block. **Remove** shows the same document.

**The document answers itself.** Its own tab carries the two buttons — **✓ Apply**
and **✕ Discard** — so nothing is ever in front of the plan while you decide:

```text
┌ frx-plan-7.md ───────────────────────── ✓ Apply   ✕ Discard ┐
│ # Rename "theme" → "appTheme"                               │
│ **2 files moved · 1 file deleted · 8 files edited**          │
```

That replaces a modal, and the modal was not a cosmetic problem. VSCode's modals
are *application*-modal: it blocked the whole workbench, so the document it
pointed at ("the plan is open beside this dialog") could not be scrolled or
clicked until you had already answered. You saw what a rename would do only after
agreeing to it — the one thing a preview exists to prevent.

**A preview can carry buttons**; just not in its body. Its tab's toolbar is where
`frx.routes` and `frx.flow` had been living all along, and it is where ✓/✕ live
now, gated on a context key raised exactly while the plan's own tab is active.

Three things end the wait and nothing else does: ✓, ✕, and closing the tab (a No).
Moving to another tab deliberately does not — following a path out of the table is
the reading the plan is *for* — and neither does dragging the plan into another
editor group, which VS Code reports as a close and an open. A plan that cannot
be shown at all (read-only workspace storage, say) is a No with an error saying
why, never a silent one. While an answer is outstanding a status-bar chip
says so, and clicking it **shows the plan** rather than applying it: there is no
route to applying that does not go past the plan.

**The extension ships no renderer for this.** The document is drawn by the
built-in markdown preview, the same platform renderer the
[Flow view](#flow--a-pages-use-cases-as-a-sequence-diagram) uses. It is opened
through `vscode.openWith` rather than `markdown.showPreview`, and that is
load-bearing: the preview-as-custom-editor gives the tab a **`uri`**, where
`markdown.showPreview` gives a webview tab carrying only a `viewType`. Only the
first can say *which document* a closed tab held — which is what makes "closing
the tab is a No" exact, and what stops the buttons appearing on an unrelated
markdown preview.

**Every plan gets its own document** — hence the number in the tab name, and
hence a tab and its file that are both retired the moment you answer. Plans used
to share one path, and that was wrong twice over: VSCode caches a text model by
URI and keeps it alive past the editor that used it, so writing a new plan to a
familiar path and reopening it rendered *the previous one* (ask for a removal
right after a rename, and the rename's plan is what appeared); and with one path,
a plan replacing another could not close "the plan tab" without closing the tab
its replacement had just opened. A fresh path has neither problem.

And the document is built from the CLI's
[machine plan](https://github.com/pro100andrey/flutter_redux_templates/blob/main/tools/README.md#machine-readable-output) (`rename --json`), not by
re-parsing the human report: rendering a table needs the plan as data.

Discarding leaves nothing written; closing the tab forgets it.

**What ran is checked against what you read.** Because the answer can now wait as
long as you like, the tree can move in between — and `--apply` recomputes from
disk rather than replaying the preview, so it always derives correct edits for the
tree as it stands, but not necessarily the ones you were shown. The apply runs
with `--json` too and the two changesets are compared; when they differ, the
notification says so (`the tree changed since the plan: 9 files edited, where the
plan showed 8 files edited`). Checked rather than prevented: the CLI's pre-flight
and atomic rollback already cover the cases that are actually dangerous, and what
was left — that what ran might not be what you read — is said out loud instead of
smoothed over.

The native refactor-preview panel was considered and set aside, and the reason is
worth recording: it would render paths as a real file tree with inline diffs, but
its per-change checkboxes are only honest if the **editor** applies the edits —
and application belongs to the CLI, together with formatting, the derived-docs
refresh and codegen. Splitting that to get a prettier preview is a larger decision
than a presentation change can make.

### Add action

**FRX: Add action…** (the `+` on a slice, the state-file lens, the palette or the
overlay) scaffolds a `ReduxAction` into a slice, in one window: type the name,
press Enter.

- **The slice** is the one it was asked from — the row, the lens, or the file
  being edited, when that is in a slice's folder. It is in the title, with a row
  to choose another. Only when none of them says is it asked first.
- **The kind** is a row under the name, the one used last time first:
  - `sync` — `AppState? reduce()`
  - `async` — `Future<AppState?> reduce() async`
  - `waiting` — `extends Action with WaitingAction`
- **With mixins…** opens the async_redux behaviour mixins, read live from
  `frx list-mixins --json`, to tick any number of them, and comes back with the
  name kept. Most actions take none, so it is not asked.

**Conflicts resolve as you pick.** async_redux makes some pairs a compile error
(they collide on a private member), so a combination the CLI would refuse must
not survive the picker: ticking `debounce` unticks `retry`, and the placeholder
says which went and why. It is judged over the whole selection, newest first —
a rule phrased over what *changed* misses a conflicting pair that arrives in
one event, since both are then new.

The rows themselves never change. Removing the conflicting ones was the obvious
design and it does not work — assigning `items` clears the selection and reports
that a tick later, so the pick that triggered the rebuild is wiped a moment
after you make it. Unticking touches only the selection, and it reads better
anyway: you see what happened instead of watching a row disappear.

The exclusion is the CLI's, not the editor's: `conflictsWith` arrives with the
implications already folded in, so `noDialog` excludes `abortWhenNoInternet`
through the `checkInternet` it implies. The editor does set membership and
nothing else — it used to carry its own list of mixins, and that copy had
drifted to eight of the ten.

The CLI still resolves the rest: it pulls in a mixin's dependencies (`noDialog`
implies `checkInternet`, shown in the row) and emits the tuning overrides worth
surfacing — a `debounce` or `throttle` arrives with its duration already in the
class.

### Add tabs

**FRX: Add tabs…** scaffolds an `AutoTabsScaffold` shell with its tab pages: enter
the flow's name, then the tab names as a comma-separated list (at least two —
one tab is not a tab flow). Each name is validated the same way an artifact
name is.

The CLI writes a page + connector per tab plus the shell connector, and wires
one nested `AutoRoute(page: <Shell>.page, children: [...])` into `AppRouter`.
The first tab page opens afterwards, since that is the one you flesh out first.

### Add field

**FRX: Add field…** (overlay, palette, or the state-file lens) grows an existing
substate's `@freezed` state: enter `name:type` (e.g. `email:String?`,
`count:int`, `tags:IList<String>`), a `@Default(…)` for a non-nullable type, and
optionally a `Set<Field>Action` setter. The field is spliced into the factory
via AST, and freezed regenerates as [build_runner](#build_runner-one-decision-before-the-run)
says.

### The right-click gesture

**FRX has no folder entries.** It had three — Add Substate… on a `redux/` folder,
Add Page… on `pages/`/`connectors/`, and a "New here…" menu on any folder — and
they are gone. The clicked folder was only ever used to compute the repo root,
and the first workspace folder yields the same answer, so in a single-root
workspace (which is how this monorepo is opened) those entries carried no
information at all. The only case where the click decided anything was a
multi-root workspace holding two frx monorepos, and that is not worth two menu
entries and two visibility conditions. There, a command acts on the project of
the file you are editing, and with no such file on the one the FRX panel shows.

Two things went with them: the manifest no longer names the `redux`, `pages` or
`connectors` folders in a visibility condition, and the extension no longer keeps
its own copy of the non-substate folder list — that copy existed only because
"New here" had a clicked folder and no resolved workspace, so it could not consult
the CLI live.

**What right-click does carry is the Dart editor entry.** On a symbol in a `.dart`
file, **FRX: Rename…** resolves the artifact under the cursor through the same
identifier resolver F2 uses, and renames it without asking which one. On a symbol
frx does not own it falls back to the artifact picker: it cannot chain to the Dart
extension's rename — a menu item is a command, not a link in a chain — and hiding
it conditionally would need a CLI call on every cursor movement, since visibility
conditions are evaluated synchronously.

### Widget: archetype, then folder

**FRX: Add Widget…** asks three things: the name, the archetype, and the folder.

The archetype (`view`, `field`, `choice`, `action`, `container`) decides what
the widget takes in and which primitive it wraps — so it is asked before the
folder, whose suggestion depends on it.

The folder picker is a live `QuickPick` over `frx list-widget-dirs --json`: the
folders already in use, the archetype's usual home first and labelled as such.
Type a name that matches none of them and it appears as its own row —
`cards  ⊕ new folder`. `--dir` is deliberately open, and `showQuickPick` can
only ever return one of its items, which is why this one is driven directly.

The list comes from the CLI rather than from a directory scan here, so the
shell completion and this picker cannot disagree about what exists.

### Add selector

**FRX: Add selector…** (overlay, palette, or the right button on a slice) adds a computed getter to a
substate's `Select<Pascal>` block in the selectors facade — enter the getter
name and return type; the body defaults to reading the state field of the same
name (customize with `--expr` on the CLI). No codegen — selectors are
hand-written.

### Wire navigation

**FRX: Wire navigation…** (overlay, palette, or the right button on a screen,
which is then the source) makes one page push another:
pick the source and destination from the registered routes, pick which
`GoAction` (`push` / `replace` / `navigate`), and frx writes the `_Vm` field,
the dispatch that fills it, the argument handed to the page, and the page's own
parameter — five edits across two packages, four of which leave code that does
not compile if you stop halfway.

Both sides are picked rather than typed because `add-nav` refuses an
unregistered destination: auto_route generates no route class to push. It is
idempotent — wiring the same hop twice reports that the callback is already
there and stops.

### Flow — a page's use cases as a sequence diagram

**FRX: Flow…** (overlay, palette, or the **Flow** lens on a page connector)
renders what actually happens when the user interacts with a page: every
view-model callback, what it dispatches and how (`dispatchSync` vs an awaited
`dispatchAndWait`, drawn with activation bars), each action's mixins and the
`copyWith` field it writes, a `UserException` it can throw, guarded steps as
`alt` blocks, and where the flow navigates.

The document comes from `frx flow <page> --doc` — the same page `frx flow --md`
exports to `docs/flows/`, read out of the source AST, so it always describes
the code as written rather than a stale drawing. A page with more lanes than
one picture can hold is drawn as one diagram per interaction, each with only
the lanes it touches; a screen of fifteen regions used to come out as one
forty-five-lane drawing with every label at three pixels.

**Rendering is VSCode's own.** Since 1.121 the built-in
`mermaid-markdown-features` draws mermaid in the markdown preview, so the view
writes a markdown document and opens it there rather than shipping its own
renderer. The extension vendors nothing, and pan/zoom, **copy source** and
**open in editor** come from the platform. The two view-switching buttons —
**Navigation map** and **Flow…** — sit in the preview's own toolbar
(`when: activeWebviewPanelId == 'markdown.preview'`), and the same commands stay
in the palette, the FRX overlay, the panel, and the **Flow** lens above a page
connector.

This is why `engines.vscode` is `^1.121.0` — the release that merged Matt
Bierner's *Markdown Preview Mermaid Support* into VSCode as a built-in. On an
older VSCode the preview would show the diagram as a plain code block.

### Navigation map — the whole app in one graph

**FRX: Navigation map** (overlay, palette, or the panel's `…`) shares that
panel and zooms out: every route the router registers — nested tab children
included — and every hop between them, from `frx flow --routes`.

Hops are collected from the `GoAction` dispatches in each connector *and* in the
reducers those connectors reach, so a navigation buried in an action shows up
(marked `⚡`) — that's the edge a hand-drawn map always misses. A solid arrow is
a `push`, thick replaces the stack, dashed is a `pop` drawn back to the screen
that pushed it. The stadium node is `initial: true`, the subgraph is the guard's
`_authArea`, and a dashed border means nothing pushes that screen — you arrive
by path, deep link or a guard redirect.

Run `frx flow --md` once to export all of it to `docs/flows/`; from then on
`frx doctor` (and so this extension's Problems panel) fails when the docs fall
behind the code, with a **regenerate docs/flows** quick-fix on the finding.
Those exported files are ordinary markdown, so previewing them renders the same
diagrams — and the links between them work.

### Map — the structural picture

**FRX: Map** (overlay, palette, the panel's title bar, or a row's button, which
pins that row) opens a webview whose
purpose is **orientation**: arriving in unfamiliar code and seeing how the app is
put together. It is drawn from the session's `frx graph --json` — the read the
tree and the pickers share — and an open Map redraws in place when that read
changes: the page loads once, a new picture is drawn into it keeping its
scroll, open lists, pin and folds, an unchanged one is not sent, and a hidden
Map is drawn when it is shown again. When the workspace's project changes, an
open Map follows the new session.

```mermaid
flowchart LR
    subgraph screens["Screens &amp; actors"]
        direction TB
        persistor["AppPersistor<br>persistor"]
        pLogIn["logIn<br>/login"]
        subgraph pHome["home &nbsp;/home"]
            direction TB
            cBar["StatusBarConnector<br>consumer"]
        end
    end

    subgraph state["State"]
        direction TB
        sLogIn["logIn<br>LogInState<br>▸ 3 actions · 3 selectors"]
        sSession["session<br>SessionState<br>▸ 1 action · 2 selectors"]
    end

    persistor ---|"restores · reads"| sLogIn
    pLogIn ---|"dispatches · reads"| sLogIn
    pLogIn ---|"reads"| sSession
    pLogIn ---|"navigates"| pHome
    cBar ---|"reads"| sSession
```

The shape, not the rendering: the webview draws its own SVG — this diagram stands
in for it here, and the properties below are what that renderer adds. Beside the
picture sits a pane that says in words what the focused row's lines mean:

```text
logIn                        page · connectors/log_in_page_connector.dart
CHANGES
  logIn  onSubmit
    LogInAction
  session  onSubmit
    SetTokenAction · ClearTokenAction
READS
  logIn
    email
  session
BUILDS
  StatusBarConnector
```

One entry per row across, and under it the actions and selectors the fold hid —
each opening its own file; a trigger they all share is said once beside the row.

The panel also carries what the graph could not resolve, grouped by the reason:

```text
⚠ 2 unresolved edge(s)
dispatched, but no imported `*_action.dart` declares it
  dispatch-target  SomeFactory()      business/lib/redux/log_in/actions/log_in_action.dart
  dispatch-target  other.action()     business/lib/redux/log_in/actions/log_in_action.dart
```

**Two rows are joined by one line, however many relations run between them.** A
page that both dispatches into a substate and reads it is two relations with the
same two endpoints; drawn separately they lie exactly on top of each other —
indistinguishable anywhere, and doubling every crossing they take part in.
Direction folds in too: the picture draws no arrowheads, so two pages that
navigate to each other are one stroke. Hovering the line names every relation it
carries, and the ones running the other way are marked.

**A line's colour is what it does to state.** A line that changes it —
`dispatches`, `writes`, `restores` — is drawn in the theme's accent; a line that
only reads it is neutral. The first question on arriving anywhere is "who can
change this", and it used to take a hover per line to answer. A pair related both
ways is a changing line. Navigation stays dashed; the line a second builder keeps
is dotted. Every row carries its kind as a coloured edge in the same palette —
page, connector, service, persistor, substate — so the mixed column sorts itself
without reading the subtitles.

**Clicking a row pins it, and the pane says what its lines mean.** Hover
focuses; click holds the focus after the pointer leaves, so the picture can be
scrolled with one row's relations lit and the pane read at leisure; Esc lets go.
The pane lists the row's relations grouped by what they do and which way they
run — *Changed by* heads a substate, *Changes* an actor — each naming the row
across, the action or selector the fold hid, and what triggers it; every entry
opens the thing it names. The picture gives the shape; the pane gives the
specifics a line cannot carry. On a panel too narrow for both it becomes a sheet
along the bottom, shown only while something is focused.

**What a row builds folds, like what a substate owns.** `▸ 10 regions` on a
screen hides its regions and lands their lines on it — the same fold that puts
an action's edges on its substate — so a console app of one page and twenty-six
connectors is one screen of overview and unfolds into the detail. A row with more
than three regions starts folded; the choice is remembered across a refresh, and
so is the pin.

**Two relations never leave a row from the same point.** Each is given a slot
along the row's edge, ordered by the row it reaches so a row's fan does not cross
itself, and relations across the middle are drawn as curves rather than chords —
two that leave a few pixels apart and land far apart then stay apart the whole
way instead of converging into one stroke at each end.

**A relation inside a column runs in the margin, not across the picture.** A page
navigating to another page, or a substate read by another substate, joins two rows
on the *same* side. Drawn straight it would leave one row's right edge and enter
its neighbour's left edge, looping across the whole canvas and crossing everything
between; instead it arcs out into that column's own margin and back, bulging wider
the further it reaches — up to the width of the margin, past which the arcs share
it. Those
relations also get a say in the order, so a page that only navigates sits beside
the page it navigates to instead of sinking to the bottom.

**Composition is nesting, not wires.** A screen is built out of connectors, and
those out of more; the graph carries that as `builds` edges. Drawn as lines they
are a rope down the left margin — on a real console app, one page, twenty-six
connectors and twenty-five such lines — and the relation a reader can follow
least is the one that says how the screen is put together. So a row sits
**indented under the row that builds it**, however deep, and no line is drawn
for it. A row two things build sits under the first by name and keeps a line to
the other. What remains a wire is what a row does to state, and to rows it does
not build.

**The rows are ordered by their edges, not by name.** The number of crossings in a
two-column drawing is decided entirely by the order of the two columns, so the
columns are arranged to reduce it — each row placed near the mean position of the
rows it connects to, swept back and forth until it settles, from a number of
starting orders. Alphabetical order has nothing to do with the edges: on this
repository it left **44** crossings where **2** was available, over the same
nineteen rows and twenty lines. The arrangement is a function of the graph
alone, so re-opening the picture or refreshing it after an unrelated edit does not
rearrange it. A row nothing connects to has no place to be near, so it sinks to
the bottom of its column rather than splitting the connected ones apart. Nesting
is a constraint on the order: a built row only moves among its siblings, and a
screen is placed by the mean of everything under it, so it and its regions move
as one block.

**The shorter column is placed level with what it relates to.** Thirty-four rows
facing nine put every line on a long diagonal into a short stack, bundled beside
the taller column; the order was right and the heights were not. Each row of the
shorter column is set at the mean height of the rows across from it, kept in
order and apart, so a line runs level to the row it names — a hub substate sits
in the middle of the screen that reads it. The taller column stays a plain list,
which is what the page scrolls by. Which column that is holds across a click:
expanding a row of the placed column makes it the taller one by a few lines,
and handing the placement across on that would move every row on the page for
a click on one — so the placed column keeps the placement until the other is
shorter by half, and a refresh remembers the choice with the folds.

**A column is as wide as its widest row, and no narrower.** Measured from the
content by the layout engine, with every fold open and every list of actions
and selectors shown — the longest name at its own indent, since a row three
levels deep has lost 72px before it starts, and a name that starts folded still
counts — so a name never breaks across two lines or runs out of its box, and a
narrow panel gives up margin and gap before it gives up a column. Past that the
page scrolls sideways rather than squeezing a count onto two lines.

**Legibility comes from a skeleton, not from filtering.** Substates and pages are
always visible and form the shape of "how it is built"; **actions and selectors
collapse into counts on their owner** and expand on demand. The count of substates
and pages grows slowly as an app grows while the count of actions and selectors
grows fast, and that asymmetry is what keeps the view readable at ten times this
template's size — where an overview matters most and drawing everything degenerates
into a hairball. Four dispatches from one page into one substate are **one** line.

**Hovering a row dims everything it is not attached to.** The cheapest large win
in legibility, and the one that changes nothing about what the picture contains:
the crossings that remain stop mattering when a reader can isolate one row's
relations instead of following a line through the ones that cross it. Attached
means *directly* — the rows this one relates to and the wires between them, as
drawn, so a folded row is attached to whatever its regions' lines now reach; the
transitive reach is what `frx graph --focus X -d inbound` is for. Lines that
change state are drawn over lines that only read it, so the answer to "who
changes this" is never under a grey line where the bundle is dense.

**Every node opens its source** — a substate its state file, a page its connector,
a selector the exact getter (every selector in the app shares one file, so the
file alone answers "which file" and not "which one"). **↻ Refresh** re-reads
the session's graph, so the tree catches up too.

**Unresolved edges are shown.** A diagram reads as exhaustive, so it owes the
reader a statement of where its own edges are incomplete — the argument the CLI
already makes for naming unresolved edges, applying harder to a picture than to a
list.

#### The rule: which surface does a feature belong to?

> **The tree is an actionable inventory of what exists.**
> **The picture is the relationships between what exists.**

Apply it to a proposed feature by asking which of the two it is *about*. Hygiene
marks — `no dispatcher found`, `no reader found` — describe an **absence of
relationships**, so they belong to the tree and are deliberately absent here.
Unresolved edges describe the picture's own edges, so they are here.

Each surface keeps what the other cannot have. A tree cannot state "these three
pages dispatch the same action" without repeating the row and destroying the fact.
The picture cannot have inline actions on its items, or ambient presence in the
sidebar.

### Code lenses

On the monorepo's conventional files (always on — see [Settings](#settings)):

- `redux/<sub>/models/<sub>_state.dart` — **⚡ Add action…** and **➕ Add
  field…** above the state class, pre-filled with that substate.
- `app/lib/connectors/<x>_page_connector.dart` — **Open page** jump (shown only
  when the counterpart file exists) and **Flow**, which opens that page's
  sequence diagram.
- `app/lib/connectors/<x>_connector.dart` — **Open widget** jump to the `ui`
  file the connector wraps. No Flow: `frx flow` walks a page.
- `ui/lib/pages/<x>_page.dart` — **Open connector** jump (same condition).
- any other `ui/lib/**/<x>.dart` — **Open connector** jump to
  `<x>_connector.dart`, when there is one.

Lenses are derived from paths and a class-name regex — no CLI call, so they
render instantly. The one read past the path is a widget connector's imports:
which widget it wraps is stated there and nowhere else, since `add-widget -k
field` puts `Pin` in `pin_form_field.dart` and a widget may live in any folder
of the `ui` package. The `package:ui/` import named for the connector's stem
wins; failing that, the only `package:ui/` import; two or more and none named
is a guess, and no lens is shown rather than a wrong one.

### Doctor → Problems panel

`frx doctor` findings are mirrored into the **Problems panel** (via
`doctor --json`): errors and warnings appear as squiggles on the file they
anchor to, refreshed on activation, after every scaffold / removal /
build_runner run, and on external edits to the wiring sources (same
file-watcher as the tree). A second status-bar chip next to the watch toggle
shows the ambient health — `$(pass) doctor` when clean, `⚠ N` / red `✗ N`
otherwise — and clicking it opens the Problems panel. The overlay's **Doctor**
entry still streams the full report to the FRX output channel. The panel's
[Health](#health) lists the same findings, whether or not they have a file.

Auto-fixable findings (a missing generated part, stale `docs/flows` or
`.claude/skills`) get a **quick-fix lightbulb** — "generate missing code",
"regenerate docs/flows", "update .claude/skills" — that runs `frx doctor --fix`
and re-audits. Report-only findings (a route without a connector, or a substate
folder with a state file `AppState` does not compose, which is somebody's work
to wire back or `frx remove`) carry no fix. The fix and the
re-audit act on the project the audit read, whichever editor is active — with
two projects open, "Doctor — fix" used to be able to repair one and re-audit
the other — and a missing part is handed to a running watch rather than
stopping it.

**One fixable finding has no lightbulb, and cannot.** An
[empty artifact folder](https://github.com/pro100andrey/flutter_redux_templates/blob/main/tools/README.md#the-folder-a-substate-leaves-behind) is
fixable but anchors on no file — the Problems panel squiggles files, not
directories — so the chip counts it and Problems cannot show it. It is named in
the overlay's **Doctor** report (the FRX output channel) and cleared by **Doctor
— fix**. The asymmetry is the finding's, not the panel's.

### One inventory, two renderings

**Every capability has a command identity**, so it is findable by name in the
Command Palette, bindable to a key, and invocable from a task. The **action
overlay** carries the same inventory, grouped under the CLI's own families
(Create & wire, Edit existing, Inspect, Workflow) with each row's one-line
description — and the live watch state, which is the one thing a searchable
palette cannot show.

That is a rule, not an arrangement: **a capability appears in both indexes**, so
a new one needs no placement decision. It is worth stating because the previous
arrangement rotted quietly in both directions — three commands had no palette
entry at all (which in this editor means *visible in every workspace*, not
hidden), the action scaffolder was explicitly hidden, eight capabilities had no
command identity whatsoever, and the report-only audit was reachable only from
the overlay while the destructive **Doctor — fix** was the searchable one.

**Every command is gated on `frx.isMonorepo`.** There are no submenus: the seven
single-file scaffolders that used to hide behind a **New…** row (widget,
connector, model, enum, service, Retrofit client, theme extension) each have their
own entry now. Declaring them made existing capability discoverable; it added
none — the surface count rose, the concept count did not.

**One stated exception, for a stated reason.** The rule's subject is capabilities
of the tooling — things that change the code or reveal something about it — and a
control that acts on the tooling's *own UI* is not one. So the panel's **Refresh**
stays on the panel and out of both indexes, the way a scrollbar would; the start
and stop buttons of the **Watch** row are one capability by name, the toggle; and
**FRX: Actions…** and **FRX: Add…**, which *are* the overlay and its creating
half, are in the palette but not rows inside it. All are pinned by
`extension_contract_test.dart`, which fails if any other declared command is
missing from either index.

**A command id is checked in both directions.** The contract test and
`validate-manifest.ts` between them ask: is every *declared* command registered,
surfaced in the palette and in the overlay, and named only by menus that exist —
and is every id the *source invokes* declared. That last one was missing, and its
absence cost a renamed command: a code lens is reached by neither the manifest nor
the registration, so it kept firing an id that was gone, and only a click found
out.

### Action overlay & watch toggle

In our monorepo the status bar shows an **`frx`** item. Its icon reflects the
`dart run build_runner watch --workspace` state; clicking it opens the action
overlay. No key is bound to it: `Ctrl+Alt+F`, which was, is the editor's own
*find in list*, and FRX took it away from every list in the window. Bind
`frx.menu` yourself if you want one.

Three states, and which one you are in is `enabled` (persisted) × `running`
(a live child process) rather than one flag:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> off : workspaceState OFF
    [*] --> running : workspaceState ON — resume() on activation

    off : off (default)
    off : $(debug-start) frx  ·  overlay $(circle-large-outline) → start
    running : running
    running : $(sync~spin) frx watch  ·  overlay $(check) → stop
    stopped : enabled but stopped
    stopped : $(warning) frx watch, amber chip  ·  overlay $(warning)

    off --> running : toggle — persist ON, spawn
    running --> off : toggle — persist OFF, SIGTERM
    running --> stopped : build_runner exits on its own
    stopped --> running : toggle — restart
    stopped --> running : next reload — resume()
```

`enabled but stopped` is the state nothing *asks* for: the toggle never lands
there, only a watch dying under it does — which is why it gets an amber chip
instead of the plain icon, and why one click out of it **restarts** rather than
switching off. **The toggle branches on the process, not on the persisted
flag** — those two agree everywhere except here, and branching on the flag made
that click persist OFF, so the click the crash notification, the chip and the
overlay row all call "restart" needed a second one behind it.

- **Persisted per-workspace** — a watch left ON auto-resumes on the next VSCode
  reload (stored in `workspaceState`, not a shared setting). A watch a crashed
  window left behind is stopped first; with the toggle off nothing is stopped,
  so a watch run in a terminal is left alone.
- **Skips the build_runner question** — while the watch is running for the
  project a command writes to, it does not ask and passes `--no-build-runner`;
  the watch regenerates on save. A write into another project is asked about
  as usual.
- Watch logs stream to the **FRX watch** output channel (`FRX: Show watch
  output`, also in the overlay once the watch has run).
- **Builder failures land in the Problems panel** — the watch output is parsed
  (`E <builder> on <file>:` blocks with their `package:` locations) and each
  failure becomes a squiggle at the exact line/column; a following clean build
  cycle clears them, and so does stopping the watch.

### Shared

- **Name in any casing** — `myProfile`, `my_profile`, `MyProfile` all work
  (matches the CLI's `Casing.parse`, which also rejects illegal characters).
- **Overwrite guard** — a modal prompt instead of a silent clobber (re-runs with
  `--force` only on confirmation).
- **No plan before creating.** Destructive operations always show one, creative
  ones never do — see [Risk grading](#risk-grading).
- **Opens the new file** so you can start editing immediately. Always: if you
  scaffolded it, you are about to edit it.
- **build_runner, decided before the run** — see below.
- **Output channel** — CLI output streams to the **FRX** channel; it pops open
  automatically on failure. What the CLI warns about — a field already there,
  a `--public` page left behind the guard — is written there too and summed up
  in a notification, since the editor runs the CLI with `--json` and its human
  narration never reaches you.

#### build_runner: one decision, before the run

Every writing command runs the CLI with `--json`, and with `-b` when code is to
be generated — so build_runner runs in the package the CLI wrote to, the way
the CLI knows to, and a live watch outside the editor is handed the build just
as it is from a terminal. The file that opens afterwards comes off the same
result's absolute paths.

Whether to build is decided **once, before the command runs**, and always said
to the CLI: `-b` to build, `--no-build-runner` not to, so a `.frxrc` that
defaults the build on cannot overrule a "no". Nothing for a command whose parser
has no `-b` (the list comes from the CLI's generated contract); no build while
the watch toggle is running for the project written to; otherwise as
the project's answer says.

**A project is asked once.** Before the first command that needs generated code
writes anything — a scaffold, a field, a rename or a removal, the last two once
you press ✓ Apply — a dialog asks whether to generate code after every such
change: **Always**, **Never**, or **Just This Once**, which asks again next time.
**Cancel** cancels the command. The answer is yours, not the repository's: it is
kept in the editor for this project, and changed under **Health** in the panel
or with **FRX: Generate code after a change…**. `frx.runBuildRunner` set to
`always` or `never` overrules it, for every project that setting covers. A build
that fails after the write, or whose `dart` cannot start, is reported as that
— the change stands, the log is in the **FRX** channel — rather than as a
command that did nothing.

It used to be five policies that disagreed: the scaffolders ran build_runner
themselves in a package guessed from the human report, **Add field** passed
`-b` in ask mode without asking, rename read `ask` as never, and remove asked
after the plan. Then it was one question, at every change.

## How it runs the CLI

The extension never assumes `frx` is on PATH, and — this is the part that used to
be wrong — it never asks the operating system to find it either. It resolves the
invocation in order:

```mermaid
flowchart TD
    need(["a command needs frx"]) --> setting{"frx.path set?"}
    setting -->|yes| run["spawn it by absolute path"]
    setting -->|no| look["look for an frx <i>file</i>:<br>every PATH directory, then<br>dart install's bin dir, then ~/.frx/bin"]
    look --> found{"a file found?"}
    found -->|yes| ver{"frx --version answers?"}
    ver -->|yes| run
    ver -->|"no — some other tool named frx"| fb["dart run …/tools/bin/frx.dart<br>zero-install fallback, ~6.7 s per call<br>said out loud once in the FRX channel"]
    found -->|no| fb
```

1. **`frx.path` setting** — an explicit path to the executable, if you set one.
2. **An installed binary**, found as a *file*: each directory on `PATH` first, so
   a deliberately arranged `PATH` still decides which binary wins, then the two
   directories frx installs into —

   | | Linux | macOS | Windows |
   | --- | --- | --- | --- |
   | `dart install` | `~/.local/state/Dart/install/bin` | `~/Library/Application Support/Dart/install/bin` | `%LOCALAPPDATA%\Dart\install\bin` |
   | `install.sh` / `install.ps1` | `~/.frx/bin` | `~/.frx/bin` | `%LOCALAPPDATA%\frx\bin` |

   It is then run **by absolute path**, and confirmed with `frx --version` (which
   also rejects an unrelated tool that happens to be named `frx`).

   `dart install`'s directory is searched first. The two collide only on a
   machine that has both, and there the `dart install` binary was built from a
   checkout — by somebody working on frx itself, whose next question is whether
   the change they just made behaves. A downloaded release answering that
   question is the one wrong answer with no visible symptom.
3. **`dart run …/tools/bin/frx.dart`** — zero-install fallback. The extension
   finds the monorepo's `tools/` package (from the workspace or from its own
   location) and runs the CLI from source. Works straight from a fresh clone,
   provided the Dart SDK is on PATH and `tools/` has had `dart pub get`.

**Why step 2 searches rather than spawns.** A GUI-launched editor does not have
your shell's `PATH`: on Linux the desktop session's environment comes from
systemd, which never reads a shell rc file, and a Dock-launched VSCode on macOS
has the same hole — so the directory `dart install` told you to add is often
simply absent. Spawning the bare name `frx` and letting the child inherit that
`PATH` made "is the CLI found" depend on whether the editor happened to be
started from a terminal. Looking for the file, and spawning its absolute path,
does not.

Because of the fallback, **installing the CLI is optional** — but it is not free.
`dart run` re-compiles the CLI, `analyzer` and all, on *every* invocation, and the
extension invokes frx on every file event, tree expansion and doctor pass:

| | `--version` | `graph --json` | `doctor --json` |
| --- | --- | --- | --- |
| installed binary | 6 ms | 22 ms | 17 ms |
| `dart run` | 6.7 s | 6.7 s | 6.7 s |

So landing on the fallback is said out loud, once, in the **FRX** output channel.
The channel also names the binary that was chosen — the first line of every run
tells you which of the three you are on:

```text
$ /home/you/.local/state/Dart/install/bin/frx graph --json --root /repo   (cwd: /repo)
```

**A read that never answers is stopped.** The graph, doctor, which, flow and
upgrade-check reads carry a 120-second deadline, and a project session that
closes stops the reads it started — before, one hung `frx graph` held every
later refresh for the rest of the session. On Windows a stopped run is ended as
a process tree (`taskkill /T`), so an `frx` behind a `.bat`/`.cmd` shim goes
with the `cmd.exe` that launched it. Writes carry no deadline: `-b` builds
inside the command, and that takes as long as it takes.

Either install puts you on the fast path, and the extension finds both with no
`PATH` edit:

```bash
curl -fsSL https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.sh | sh
# …or, from a checkout:
cd tools && dart install .
```

### The pair that shipped together

The extension and the CLI share a version and are built on one tag, and the
editor reads the CLI's contract — the `--kind` sets, the doctor remedy ids —
out of generated constants. So a Marketplace update landing on a machine whose
binary was never re-installed offers options that binary rejects, and the only
symptom was "FRX failed (exit 64)". Once per session, when an installed binary
is resolved, its `--version` and the extension's are compared by major.minor: a
CLI that is behind
gets a warning with an **Upgrade frx** action (`frx upgrade`, run from the
editor); one that is ahead is told to update the extension.

Once a day the extension also asks the binary it resolved — installed, or the
one `frx.path` names — `frx upgrade --check`, and when a newer release exists
offers to install it. The two offers share one run: an upgrade asked for while
one is running answers with that one, rather than a second replacing the same
binary. Never the `dart run` fallback, which has nothing to
upgrade: that is told by where the invocation came from rather than by its
command, since on Windows the fallback runs an absolute `dart.exe` and a check
for the bare `dart` let it be asked. And never a word on failure: offline, the
release endpoint down, a binary too old to know `--check` and a check past the
read deadline all look the same from here.

## Project detection

Everything is gated on real project markers — nothing is guessed:

| Layer | Mechanism | Purpose |
| --- | --- | --- |
| Editor entry | `when: frx.isMonorepo && editorLangId == dart` | **FRX: Rename…** on the context menu of a Dart file only |
| Status bar / watch / tree / Problems | `pubspec.yaml` with `workspace:` in a workspace folder | the `frx` toggle, the FRX panel, and doctor diagnostics appear **only** in the monorepo (`frx.isMonorepo`) |
| Authoritative check | frx `AppStateSource.locate()` / `RoutesSource.locate()` | walks up to `app_state.dart` / `app_router.dart` — the single sources of truth |

No condition names a folder any more — see [The right-click
gesture](#the-right-click-gesture) for why the entries that did are gone.

## Settings

| Setting | Default | Description |
| --- | --- | --- |
| `frx.path` | `""` | Explicit path to the `frx` executable. Empty → auto-resolve (see above). |
| `frx.runBuildRunner` | `ask` | `always` \| `ask` \| `never` — `-b` or `--no-build-runner` for a writing command that takes it; `ask` asks once in each project and keeps the answer. A value outside the three reads as `ask`. Ignored while the watch toggle runs for the project written to. |
| `frx.editorRename` | `true` | Let **F2** on a substate/page symbol rename the whole artifact via `frx rename`. Off → always use the Dart rename. |

**Three, and each describes a real difference.** `frx.path` is the only way to
intervene when CLI resolution guesses wrong. `frx.runBuildRunner` has three values
and its wrong value costs time on every generation. `frx.editorRename` is the only
one whose two branches are caused from *outside* this repository — F2 may be
claimed by another extension on one machine and not another.

**Three more were removed**, because they described forks nobody takes. Their
behaviour is frozen at the value people already used:

| Removed | Now |
| --- | --- |
| `frx.openAfterCreate` | The created file **always** opens. If you scaffolded it, you are about to edit it. |
| `frx.confirmPlan` | **No plan is shown before creating** — see [Risk grading](#risk-grading). |
| `frx.codeLens` | Lenses **always** render. |

The lens setting is the one that took a real capability with it, and that is worth
naming rather than glossing: the editor's own global lens setting already hides
*every* provider's lenses, so ours added only the granularity of killing frx's
while keeping Dart's. It is dropped because nobody asked for it.

### Risk grading

> **Destructive operations always show a plan. Creative ones never do.**

Creation is the most frequent operation, and a step added there is paid every
time — while the thing a plan guards against is undone by one `frx remove`.
Rename and removal continue to show theirs **unconditionally**, as they always
have: they move and delete files across packages, and that is not undone by one
command.

The watch on/off choice is **not** a setting either — it lives in per-workspace
state and is driven by the status-bar toggle.

---

## Develop

TypeScript, compiled to CommonJS in `out/` — VSCode loads `out/extension.js`.

```bash
npm install
npm run compile     # or: npm run watch
npm test            # compiles first, then node --test over out/test
npm run typecheck   # tsc --noEmit, the CI gate
```

Open `tools/vscode/` in VSCode and press **F5** (run `npm run watch` alongside
so edits recompile). A second "Extension Development Host" window launches with
the extension loaded; open the monorepo there, right-click a symbol in a `.dart`
file, and check the `frx` item in the status bar.

`tsconfig.json` runs under full `strict`. One setting is load-bearing and worth
knowing before you touch it: the tests swap in a mutable `vscode` stub through
the module loader and reach into it by identity, which survives TypeScript's
`__importStar` wrapper only because that wrapper installs live getters. For the
same reason a test that replaces an export (`frx.run = …`) must import the
module with `import x = require('…')` — a plain `import * as` would hand it a
wrapper, and the stub would never reach the module under test.

`extension.ts` is pure wiring (activate + command registration); everything
else lives under `src/`, split into layers:

```text
tools/vscode/
├── extension.ts            # activation + wiring: services + command registration
├── src/
│   ├── app.ts              # the `App` context every command handler receives
│   ├── session.ts          # one project: its watch, panel, audit, lenses, providers, refresh
│   ├── source_watcher.ts   # the file events that mean the project changed
│   ├── graph_store.ts      # the session's one `frx graph` read, shared by tree, Map, pickers
│   ├── graph_model.ts      # what a substate owns, how an action is titled (pure)
│   ├── refresh.ts          # the one place a refresh starts; what counts as generated
│   ├── project.ts          # which project a command acts on, and the frx it acts with
│   ├── resolve.ts          # finding the CLI and the `dart` behind it
│   ├── frx.ts              # running the CLI (Invocation/RunResult, deadline/abort), output channel
│   ├── proc.ts             # starting a process and collecting what it writes; how a .bat launches
│   ├── upgrade_check.ts    # CLI ↔ extension version check, the daily `upgrade --check`
│   ├── queries.ts          # typed --json reads (graph/doctor/which/flow) + plan parse
│   ├── paths.ts            # locating the project
│   ├── discover.ts         # finding the installed CLI (pure: PATH + dart install)
│   ├── layout.ts           # ordering the picture's columns to reduce crossings (pure)
│   ├── naming.ts           # casing (camel / pascal / strip*) — pure
│   ├── config.ts           # typed accessors for the frx.* settings
│   ├── ui.ts               # what is asked: prompts, pickers, confirms
│   ├── feedback.ts         # what is shown after a run: failures, warnings, the file opened
│   ├── diagnostics.ts      # publishByFile (findings → DiagnosticCollection)
│   ├── scaffold.ts         # the create-and-wire engine (create, runScaffold, the -b decision)
│   ├── doctor.ts           # doctor audit service (Problems + status chip) + run/fix
│   ├── watch.ts            # build_runner watch process + status-bar toggle
│   ├── buildlog.ts         # pure parser: watch output → Problems findings
│   ├── codegen_choice.ts   # whether a change generates code: asked once per project, kept
│   ├── tree.ts             # the panel's App section: state and screens
│   ├── health.ts           # the panel's Health section: audit, watch, build_runner
│   ├── codelens.ts         # code lenses
│   ├── cursor.ts           # what artifact the cursor is on (F2 + the editor entry)
│   ├── rename_provider.ts  # F2 → frx rename        code_actions.ts # doctor quick-fixes
│   ├── map/                # FRX Map, the extension's side
│   │   ├── picture.ts      #   the graph folded into a structural picture (pure)
│   │   ├── html.ts         #   the webview's HTML and the order its scripts load in (pure)
│   │   └── panel.ts        #   the panel: opened, kept drawn, answered
│   ├── page/               # the Map's page — the one code here that runs in a browser
│   │   ├── state.ts        #   what the page's scripts share
│   │   ├── rows.ts         #   the two columns
│   │   ├── wires.ts        #   the lines between them
│   │   ├── pane.ts         #   the focused row in words, and the gaps
│   │   ├── map.ts          #   entry: draws, redraws → media/map/ (tsconfig.page.json)
│   │   ├── picture.d.ts    #   the picture's shape, read by src/map/ and the page alike
│   │   └── webview.d.ts    #   acquireVsCodeApi, as the page sees it
│   ├── flow_view.ts        # FRX Flow: diagram → markdown → the built-in preview
│   ├── plan_view.ts        # a rename/removal plan, shown and answered
│   ├── plan_markdown.ts    # the plan as a markdown document, and as a summary
│   ├── scratch.ts          # where the previewed documents are written
│   ├── generated/          # contract.ts + graph.d.ts, generated from the CLI (`xtask contract`)
│   └── commands/           # command handlers on the shared `app` context
│       ├── create.ts       # substate, page, nav, action, field, selector, tabs
│       ├── scaffolders.ts  # the single-file scaffolders and add-package
│       ├── artifact.ts     # rename / remove
│       └── menu.ts         # the FRX action overlay, and the panel's `+`
├── test/                   # node --test suite (see below)
├── media/map/              # the Map page's stylesheet, and its compiled scripts (gitignored)
├── out/                    # compiled output — what the VSIX ships (gitignored)
├── validate-manifest.ts    # CI gate: declared ↔ registered ↔ invoked ↔ menus
├── tsconfig.json           # the extension (Node, CommonJS)
├── tsconfig.page.json      # the Map page (browser, plain scripts)
├── package.json
└── README.md
```

**Tests** — `npm test` compiles, then runs a `node --test` suite over `out/test`
(a small `vscode` stub in `test/helpers.ts` lets the modules load under plain
node). It covers the pure logic (`naming`, the `queries` --json/plan parsing, the
`buildlog` parser, `discover`'s CLI resolution, `layout`'s column ordering), the
renderers that turn a CLI read into a document or a picture (`plan_view`,
`flow_view`, `map`), the watch toggle's state machine (through a `spawn` seam,
so no `build_runner` runs), the tree and code-lens item building, `cursor`'s
symbol→artifact mapping, the doctor quick-fixes, the overlay's rows, the
`pickSubstate`/`pickArtifact`/`--dir` pickers, and a load-smoke over every module
(catches a broken require path or circular-load break). The Map page itself runs
under jsdom in `test/map_page.test.ts` — the wires a picture yields, the focus,
the pane, the folds, the gaps, what a refresh remembers — because the text-only
tests over the compiled scripts let two regressions through that a DOM would have caught;
jsdom lays nothing out, so the column placement stays a browser's to check. The
page is TypeScript (`src/page/`), checked against the same `Picture`
types `src/map/picture.ts` builds, so a field renamed on one side of the webview
boundary fails to compile on the other; `map.test.ts` parses the compiled
scripts, the one thing a type check of the source cannot say about its output.
`npm run validate` runs the manifest gate; the palette ↔ overlay contract is
pinned on the CLI side by `tools/test/extension_contract_test.dart`.

### Integration tests in a real VS Code

`npm test` runs against a hand-written `vscode` stub (`test/helpers.ts`), which
is what makes it fast and what keeps it from proving anything about the host.
`npm run test:integration` downloads a VS Code into `.vscode-test/` (ignored),
opens this monorepo in it with every other extension disabled, and runs
`test/integration/suite/` under mocha inside the host: the extension activates,
every command the manifest contributes is registered, `frx.doctor` runs to
completion. Headless runners need a display — CI uses `xvfb-run -a`.

## Build & install a VSIX

Packaging uses [`@vscode/vsce`](https://github.com/microsoft/vscode-vsce)
(listed as a devDependency).

```bash
cd tools/vscode

# Option A — with npx, no install:
npx @vscode/vsce package                 # → frx-<version>.vsix

# Option B — via the package scripts:
npm install                              # pulls in @vscode/vsce
npm run package                          # → frx-<version>.vsix

# Install the built VSIX into VSCode:
npm run install:vsix                     # reads the version out of package.json
```

You can also install a `.vsix` from the UI: **Extensions** view → `…` menu →
**Install from VSIX…**. From the monorepo, `dart run :xtask ext -- --profile
<name>` (in `tools/`) does compile → package → install into a named VSCode
profile in one step — which matters, because a VSIX installed into the Default
profile is invisible while you work in another one. `$PROFILE` stands in for
the flag, so `PROFILE=<name> dart run :xtask install` is the everyday spelling.

## Releasing

One tag ships the CLI and the extension together, because the extension reads the
CLI's contract out of generated constants and a version pair that can drift will:

```bash
cd tools && dart run :xtask version -- 1.2.3
git commit -am 'v1.2.3' && git push origin main
# once CI on that commit is green:
git tag v1.2.3 && git push origin v1.2.3
```

The verb writes every file that carries the version: the three declarations
(`tools/pubspec.yaml`, `tools/lib/src/util/version.dart`, `tools/vscode/package.json`
with its lock), the CHANGELOG's `## Unreleased` heading, renamed to the version,
and the `.claude/skills/.frx-owned` stamp the CLI derives. By hand, the stamp is
the one forgotten: v0.3.0 and v0.3.1 each shipped the version before. The
template needs no repack for a bump — the skills are not packed; `frx create`
writes them from the binary.

`.github/workflows/release.yml` refuses the tag unless those three already agree
with it, then compiles `frx` for macOS (arm64, x64), Linux (x64, arm64) and
Windows (x64) and attaches the archives and the VSIX to a GitHub release with a
`checksums.txt`. A tag with a `-suffix` ships as a prerelease, which `install.sh`
does not resolve to.

**It publishes nothing, and needs no secrets.** The Marketplace copy is uploaded
by hand — [manage page](https://marketplace.visualstudio.com/manage) → the `frx`
extension → **Update**, with the `.vsix` taken off the release. Automating it
needs a PAT, a PAT needs an Azure DevOps organisation, and a new organisation now
has to be linked to an Azure subscription; the job that did it is in the history
if that ever becomes worth arranging.

So the step to remember after tagging is the upload. Nothing fails if it is
forgotten — the release is complete either way — which is exactly why it is worth
writing down: the symptom is a Marketplace listing quietly three versions behind.

**Cursor, Windsurf and VSCodium** cannot install from Microsoft's marketplace at
all — its licence permits only Microsoft's own products. For those the `.vsix` on
each release is the only route: `code --install-extension frx-<version>.vsix`, or
the Extensions view's `…` menu → **Install from VSIX…**.
