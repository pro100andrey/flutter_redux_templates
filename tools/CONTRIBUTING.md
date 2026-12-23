# Working on frx

This is for changing the CLI or the extension. What frx does, and how to use it,
is in the [README](README.md); the extension's own notes are in
[`vscode/README.md`](vscode/README.md).

---

## Build & run from a checkout

`tools/` is a **standalone package** (kept out of the pub workspace so its heavy
`analyzer` dependency stays isolated), so it has its own `pubspec.yaml`.

```bash
cd tools
dart run :xtask --list                     # what you can run, grouped by who runs it
PROFILE=Flutter dart run :xtask install    # the CLI on PATH + the extension in that profile
dart run :xtask check                      # the gates a person runs before calling work done
dart run :xtask --dry-run install          # what that would do, without doing it
```

The tasks are **data**, in [`xtask.yaml`](../xtask.yaml) at the repository
root, run by [`package:xtask`](https://pub.dev/packages/xtask): a body is argv,
no shell sees it, so a task is the same command on Windows; `--dry-run` says
what would run and `--why` says what put it in the plan. The handful with real
logic in them — the version bump across six files, the VS Code profile check
— are **verbs**, Dart functions in `bin/xtask/` that the file names by
`do:`; that is why the command is spelled from `tools/`, the package whose
entry point carries them. CI names no command of its own: each job runs one
gate set (`ci-workspace`, `ci-tools`, `ci-installers`, `ci-extension`; the
release workflow `release-cli` and `release-vsix`), and the `ci-drift` task in
`check` refuses a workflow step that drifts from that. `install` is a gate set
too — the whole loop: `dart install` for the binary, then package → install
the VSIX.

**The profile matters** — VSCode installs extensions per profile, so a VSIX put
in the Default profile is invisible while you work in another one. `profiles`
lists them and shows which frx build each holds. A verb reads `$PROFILE` and
`$CODE`, so set the profile once (`export PROFILE=Flutter`) and forget it;
`-- --profile <name>` after a single task's name overrides it.

Doing it by hand instead:

```bash
cd tools
dart pub get

# Run without installing:
dart run bin/frx.dart <command> [args]

# …or install it on PATH as `frx`:
dart install .
frx <command> [args]
```

---

## Two rules for anything new

Read these **before adding a command, a flag, or a scaffolded line**. Each is a
test to apply to what you are proposing, not a record of what was decided before.

### The surface criterion

> A feature earns its place in frx only if it does something its consumer cannot
> do more cheaply another way.

Apply it by naming the cheaper way and checking that it fails. The alternatives
worth ruling out, in the order they usually apply:

| Could the consumer get this from… | Then frx should not carry it |
| --- | --- |
| a text search | …unless the answer needs Redux semantics a search cannot see |
| the Dart analyzer / type system | …unless the fact is about *this* architecture, not about Dart |
| the editor's own commands | …unless it needs the project's conventions to be right |
| one command already here, plus a flag | …a second command is the wrong shape |

The same rule **prunes and generates** — which is the sign it is a rule rather
than a preference. It is why the folder context-menu entries went (the clicked
folder was only ever used to compute the repo root, which the first workspace
folder yields for free — see the [extension README](vscode/README.md)) and why
the graph gained direction (nothing else can say that changing a session token
reaches a selector, then a composite selector, then the auth guard — see
[The whole app as one graph](README.md#the-whole-app-as-one-graph)).

Note what the criterion is *not*: an argument about how often a thing is used. A
frequent operation that the editor already does well still does not belong here.

### The completion boundary

> frx wires what an artifact **implies** and leaves what is **chosen**.

Apply it to each line a scaffolder would write: is it a *consequence* of the
artifact existing, or a *decision* somebody makes? A consequence gets wired; a
decision is left, and left visibly — `frx graph` reports an action nothing
dispatches as a **fact rather than a defect**, because the caller may be the code
you are about to write.

This is a codification, not a new policy. It already explained six of the seven
boundaries that existed when it was written, and the seventh is the one it
corrected:

| Scaffolder | Implied — wired | Chosen — left to you |
| --- | --- | --- |
| `add-field` | the `Select…` getter (`--no-selector` opts out) | what reads it |
| `add-substate` | state, starter actions, the `AppState` field + `initial()` entry, the selectors facade, the change log entry | what dispatches the actions |
| `add-page` | page, connector, `AutoRoute` entry, auth-area membership | any navigation **to** it (that is `add-nav`) |
| `add-widget` | the widget | where it is used |
| `add-action` | the action | whatever dispatches it |
| `add-retrofit` | the client | anything that calls it |
| `add-action -k waiting` | the action **and** the substate's `isWaiting` getter | whatever dispatches it |

The last row was the exception that made the rule worth writing down: the reader
for a waiting action was left out while `add-field`'s reader was wired, and
`add-field`'s own justification — a field a connector cannot read is half-wired —
transfers to it word for word. See [Actions](README.md#actions).

Two corollaries fall out, and both are already how this CLI behaves:

- **A spare unread getter is a fact, not a defect.** This is a template people
  clone; a selector can be API offered to whoever builds on it.
- **Never clobber what the author wrote.** An implied line that is already there
  is reported as present and left alone, never overwritten.

### Admitting a placement rule

The audit's [placement findings](README.md#placement-findings) live in frx rather
than in an analyzer plugin because `tools/` sits outside the pub workspace by
design, so a plugin could not reuse the module that owns the naming conventions
and they would fork — the failure this repository has already paid for once.

**A rule ships only if its syntactic form cannot be wrong in the common case.**
Each of today's keys on something present or absent in the source — a folder, a
filename convention, an annotation, the `equals:` list a view-model states.
Placement, not inheritance: parsing can judge where a declaration sits, but not
soundly what a class *extends* — aliases, re-exports and intermediate bases
defeat a syntactic reading, so type-relationship rules stay with the analyzer.

---

## Architecture

Thin commands over well-separated layers — adding a generator, a naming
convention, or a generated-file suffix is a one-place change.

The directories of `lib/src` are listed lowest first, and each imports only from
the ones before it; a row that names several holds peers that import neither
way. [`test/layering_test.dart`](test/layering_test.dart) holds that order: it
reads every directive off the parse tree and fails on an import that points
sideways or up, and on a directory it has no layer for — so a new directory is
placed on purpose rather than wherever its first import happens to point. No
exception is left in it.

```text
lib/src/
  util/        what knows nothing of the architecture: Casing (name
               normalization), DartNames (can a typed name become Dart), prompt
               (the wizard), console (the swappable stdout/stderr sink),
               FrxRefusal, frxVersion, the exit codes, isGenerated() — which
               paths are build_runner output
  config/      FrxConfig — .frxrc loading + flag injection
  ast/         parsing and splicing Dart, without knowing which project:
               SourceIndex — read+parse a file once per scope, `unit` to read
               (recovered when broken) and `snapshotToEdit` to splice (refused
               when broken); ast_edit — the splice every editor makes, and
               EditOutcome, the shape every editor's result has; Construction —
               a constructor told from a call, unresolved; declarations — a
               class, getter, method or named constructor by name;
               field_parameters — a constructor and the fields it sets, in the
               body or in the class header; import_edits — an import added in
               its place or taken out; RenameEdits
               — one file's rename, off the token stream, so an identifier is
               never confused with a word inside a string; VmReader — a
               view-model's fields, for the equality check; workspace_uri — a
               directive's URI resolved to a file; FileSource — the spine every
               reader-editor above shares
  workspace/   FrxWorkspace — the repo root & packages, found once; locateFile;
               pubspec — the one reader of a package's dependencies;
               TypeImports, ProjectTypeImports — what a generated file must
               import to name a type; MaterialLibrary — which Material it
               imports
  model/       SubstateArtifact, PageArtifact, WidgetArtifact — the SINGLE home
               for naming conventions (field, stateType, routeType, …);
               NamingConvention — the same conventions read *backwards*;
               ArtifactKind; SelectorShape — what a selector declaration *is*;
               placement — where a declaration belongs, for the audit
  redux/       AppStateSource, SelectorsSource, StateSource, StoreSource
  routing/     RoutesSource (and connectorFor — where the router finds a
               page's connector), NavSource, TabShellSource
  engine/      Changeset — the planned edits, a value; transaction — all of
               them or none, the journal that undoes them, and the rollback
               boundary a batch widens; apply — a changeset carried out and
               what is owed after; format — `dart format` over the lines a
               command wrote; build_order — the owed codegen, a package after
               what it depends on; build_step — one build_runner, or the
               hand-off to a live watch; write_path — plan, guard, apply,
               report; WriteReport (the machine write format); dart_process —
               how `dart` is started on this machine; watch supervision; diff
  scaffold/    project_identity — what can name a new project;
               ArtifactTemplates + the scaffolders — string templates, run
               through `dart format` afterwards like every other write
  flow/        FlowReader + RouteMapReader (behaviour read out of the AST),
               ActionIndex (the one rule for which action a dispatch means),
               ImportResolver — which file a name in this one comes from, a
               barrel walked once; scope and dispatch_expression — what a name
               means where it stands, and what an expression dispatches;
               mermaid renderers, FlowDocs (the docs/flows export & its check)
  graph/       GraphReader — joins every reader above into one AppGraph,
               with the seams it could not follow named rather than dropped:
               GraphRead, each file read once, and a pass per question over it
               (dispatch, selector, composition); orphans — what frx found no
               use of; focus — the part around one node
  skills/      the agent skills, rendered from the commands they are handed
  upgrade/     frx's own self-update
  template/    the packed project template `create` unpacks
  audit/       the checks `doctor` walks, and the Finding/Fix they report —
               a remedy is named once, and one check runs on its own
  commands/    WritingCommand — the base every command that writes extends;
               Wiring — an edited file and what to say about it;
               TargetResolver, SubstateTarget — a name on the command line
               resolved to an artifact; flow_docs_refresh — the docs/flows
               refresh a write settles with; remove/, rename/
  command_runner.dart   FrxRunner — registers the commands, applies .frxrc
  version_files.dart    where the version is declared, for xtask and its test
  contract/    the editor's generated constants, read off the runner
bin/frx.dart   the entrypoint;  bin/xtask/ — the repository's task verbs
```

The wiring sources read through the index and return **edited source strings**
— they never write — so they are testable without a repository on disk. A
command's job is to return a `WritePlan` from `planFor` — a `Changeset` of
writes, edits carrying their before, moves and deletes, plus what to say about
them. `WritingCommand` declares the shared flags, opens one source index for the
plan, reads its flags into `WriteOptions` and hands both to the engine, which
carries the plan out. No command decides what applying a change means, and none
reads another's flags by name: `--force` overwrites only where the base declared
it so.

One path, and the rollback boundary sits inside it:

```mermaid
flowchart TD
    cmd["a command returns a WritePlan<br>writes · edits (carrying their before) · moves · deletes"]
    cmd --> pre["the write path: the plan, the collision guard, --dry-run / --diff"]
    pre --> tx

    subgraph tx["WriteTransaction — the rollback boundary a batch widens"]
        direction TB
        t1["apply each step, recording how to undo it"]
        t1 --> t2["a delete captures its content first,<br>which is what makes delete-before-write recoverable"]
    end

    tx -->|"a failure anywhere"| undo["unwind every step · exit 70<br>indistinguishable from a write never attempted"]
    tx -->|"every step landed"| post

    subgraph post["post-write — outside the transaction, rolls nothing back"]
        direction TB
        p1["dart format"] --> p2["docs/flows refresh"] --> p3["build_runner,<br>or hand it to a live watch"]
    end

    post -->|"all ran, or format / refresh warned on stderr"| ok["exit 0 — the whole changeset landed"]
    post -.->|"a -b build failed, or dart could not start"| built["non-zero — over a changeset that landed, and said so"]
```

The dotted edge is the deliberate part: undoing a correct edit because a later
step failed is the worse outcome, so the tail reports its own failures and
leaves the change in place. A build that fails or cannot start is the one that
changes the exit code, because it is the one a script has to act on — see
[Machine-readable output](README.md#machine-readable-output).

`batch`, `create` and `doctor --fix`'s repairs reach `apply` directly (a batch
`settle` too), because none of them has a plan of its own to print. They still
hand their changeset to the one applier, and a batch's report is assembled from
the same `WriteReport` and `plannedBuild` pieces rather than a second time.

---

## Repacking the embedded template

The archive `frx create` unpacks is a derived artifact, so it goes stale the
moment the repository moves — including a change to a test or a doc, because
those are in it too.

```bash
cd tools && dart run :xtask template
```

Base64 rather than a byte list because the payload stays one string literal:
404 KB of archive is 539 KB as base64 and **1.9 MB** as `const List<int>`, which
is also 400 000 elements for the analyzer to hold rather than a single token. It
is a Dart source file at all because a `dart install`ed executable has nowhere to
put a data file beside itself.

`template_freshness_test.dart` fails when it is behind, and names the files that
moved rather than reporting that a megabyte of bytes differs. It compares decoded
*content*, not archive bytes: two packs of an identical tree are not identical,
because gzip framing and tar headers carry timestamps.

---

## Testing

```bash
dart run :xtask test    # dart test + the extension suite
dart run :xtask check   # the local gates; CI runs the ci-* gate sets

dart test               # unit + command + E2E + reality (~1,200 tests)
```

Four tiers, each answering something the others cannot:

**Unit** — pure functions over strings: casings, diffs, templates, `Construction`
(the AST reader), `Changeset`. No disk.

**Command, in-process** — `test/support/in_process.dart` runs `frx <args>` as a
function call and captures what it writes, because the console is a swappable
sink (`lib/src/util/console.dart`) rather than `stdout` directly. Before that,
covering one command meant a fixture repo plus a subprocess, which is why
fifteen of the twenty-seven had no test at all. `commands_test.dart` also runs
six reads **both ways** — in process and through the real binary — and requires
the same bytes, a usage error included, down to which stream it lands on. The
sink is a test double, and a double that quietly behaves differently from the
real thing is this repo's most expensive recurring bug.

**E2E, subprocess** — `test/support/fixture.dart` builds a minimal-but-real
monorepo in a temp dir and shells out to the real binary, asserting that
add→remove and rename↔rename-back are **byte-clean** on the wired files. That
property is invariant under a *systematic* error in the writer, which is what
the next tier is for. `dart run bin/frx.dart` recompiles the CLI — `analyzer`
and all — on every call (~4.9s), so the fixture builds a kernel snapshot once
(~2.5s) under `.dart_tool/` and runs that (~0.2s each). It is rebuilt whenever
a `lib/` or `bin/` source is newer, so it cannot mask an edit.

**Reality** — `reality_test.dart` runs frx against the actual monorepo at `../`
and asserts invariants rather than snapshots: every substate node has a file
that exists, every route class auto_route *generated* appears as a page node,
the unresolved kinds match an allowlist. It is the only tier that can disagree
with frx about the world. Skipped outside the monorepo, so CI runs it in the
`ci-workspace` gate set, where the Flutter packages are resolved.

Beside the tiers, a handful of tests read the repository rather than run frx,
and each holds one thing that would otherwise drift in silence: `layering_test`
the directory order above; `readme_command_map_test` and
`readme_graph_schema_test` the README's command map and graph schema against
the commands and `graph_model.dart`; `skills_freshness_test`,
`contract_freshness_test` and `template_freshness_test` the files derived from
the CLI; `version_test` the three version declarations.

CI ([../.github/workflows/ci.yml](../.github/workflows/ci.yml)) runs the same
gates on every push.
