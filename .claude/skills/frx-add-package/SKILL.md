---
name: frx-add-package
description: >-
  A whole workspace member is missing — `add-model`, `add-enum` or
  `add-retrofit` refused because the package it writes into is not in this
  project. Wired by `frx add-package` (alias `apkg`). Do NOT hand-write
  this artifact or edit the files it wires — run the command.
paths:
  - "pubspec.yaml"
---

# `frx add-package`

Add an optional workspace member (models, http_client, storage).

```
frx add-package <kind>
```

## Which packages are optional

Each package below is optional, and a project may have been created without it
— `frx create --without <kind>,…` is what leaves one out. `app`, `business`,
`ui` and `localization` are not — the app does not compile without them, so
there is nothing to add.

| kind | holds | written into by |
| --- | --- | --- |
| `models` | Shared freezed models and converters | `add-model`, `add-enum` |
| `http_client` | Dio + Retrofit API clients and interceptors | `add-retrofit` |
| `storage` | Key-value persistence behind BaseKeyValueStorage | nothing |

## What it writes

Five files and two kinds of edit, applied together or not at all: the package's
`pubspec.yaml` (with `resolution: workspace`, the line that makes it a member),
`analysis_options.yaml`, `build.yaml` where a builder runs, `.gitignore`,
`lib/.gitkeep` — one entry spliced into the root pubspec's `workspace:` list,
and the path dependency spliced into each package that declares it
(`models` in `business` and `http_client`; `http_client` in `business`; `storage` in `business`).

## After it runs

**`flutter pub get` from the workspace root, before anything else.** A new
member changes what pub resolves, and until it has run the package is a
directory the analyzer cannot see. That is why this command runs no codegen of
its own — build_runner needs the resolution it just invalidated.

## Before you run it

- It declares the dependency in the packages the template declares it in,
  and nowhere else. A **different** package that wants to import
  `package:models/…` still needs the entry in its own `pubspec.yaml`.
- Asking for a package that is already a member is not an error: it writes
  nothing and says so.

## Flags

```
-h, --help           Print this usage information.
    --dry-run        Show the planned changes without writing.
-f, --force          Overwrite existing files.
    --[no-]format    Run `dart format` on the changed files.
                     (defaults to on)
    --json           Emit the changeset as JSON instead of the human report (with --dry-run it is marked not applied).
    --root           Repo root to search from.
```

`--dry-run` prints the plan and keeps nothing; `--json` prints the
changeset as data, its `warnings` being what the human report marks ⚠;
`--force`: overwrite existing files. A non-zero exit means none of it
landed.

## After

`frx doctor`, then `dart analyze`. When the feature is finished and before the
next one starts, `frx graph` — it lists what it found no use of. Search for a
name before removing it: the list includes live code.
