import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../ast/source_index.dart';
import '../config/frx_config.dart';
import '../util/ancestors.dart';
import '../util/paths.dart';
import '../util/refusal.dart';
import 'pubspec.dart';

/// Walks up from [startDir] (or the current directory) until an ancestor
/// containing [marker] (a repo-relative path) is found, returning that ancestor
/// directory. Throws [FrxRefusal] with `describe(origin)` when neither the walk
/// up nor the search below finds one.
///
/// The single root-finding primitive: [FrxWorkspace], `AppStateSource` and
/// `RoutesSource` all resolve their roots through it, each supplying its own
/// marker and not-found message. The climb itself is [nearestAncestorWith],
/// shared with the walks that want no search below.
///
/// **Up first, then down.** Walking up alone assumes the project is at or above
/// where you stand, which is true only when the project *is* the repository. A
/// template unpacked into somebody else's monorepo is not: `bloom/` is a pub
/// workspace whose own root has no router, and the app sits in
/// `apps/tm_console`. Every command run from `bloom/` failed with "run this
/// from inside the monorepo" while the project was one directory down — a
/// correct message about the wrong assumption.
///
/// The search below is deliberately narrow. It answers only when **exactly
/// one** project is under [startDir]; with two, picking one would mean writing
/// into an app nobody named, so it stays an error and says which ones it found.
Directory walkUpForMarker(
  String? startDir,
  String marker,
  String Function(String origin) describe,
) {
  // Absolute *then* normalised, and the order is the whole point: `p.normalize`
  // leaves a bare `.` as `.`, and `Directory('.').absolute` concatenates
  // without normalising, so normalising first still produced `<cwd>/.` — which
  // then travelled into every path the command printed and every `--root` it
  // passed on. Caught by review after the first fix claimed to have closed it.
  final origin = p.normalize(p.absolute(startDir ?? Directory.current.path));
  if (nearestAncestorWith(Directory(origin), marker) case final above?) {
    return above;
  }

  final below = _searchBelow(origin, marker);
  if (below.length == 1) {
    return below.single;
  }

  if (below.length > 1) {
    final names = below.map((d) => p.relative(d.path, from: origin)).toList()
      ..sort();
    throw FrxRefusal(
      '${below.length} frx projects are under "$origin" '
      '(${names.join(', ')}). Pass --root to name the one you mean.',
    );
  }
  throw FrxRefusal(describe(origin));
}

/// The downward search, run only where it can pay off and only once per
/// question.
///
/// **Two bounds, and both were bought with a cost that showed up in review.**
///
/// The scan used to run on *every* failed walk-up, so a command typed in a home
/// directory walked three levels of everything under it before reporting the
/// same "not inside a frx project" it used to report instantly. Now the origin
/// has to look like somewhere a project could have been unpacked — a directory
/// with a `pubspec.yaml` or a `.git` — which is true of `bloom/` (the case this
/// exists for) and false of the places the cost was paid in.
///
/// And `TargetResolver` asks this three times per command, once per marker
/// (`app_router.dart`, `app_state.dart`, …), so one `frx remove` outside a
/// project paid for three full scans. Memoised per question, which is safe for
/// a process that lives for one command.
List<Directory> _searchBelow(String origin, String marker) {
  final dir = Directory(origin);
  final plausible =
      File(p.join(origin, 'pubspec.yaml')).existsSync() ||
      Directory(p.join(origin, '.git')).existsSync();
  if (!plausible) {
    return const [];
  }

  final question = (origin, marker);
  return _searched.putIfAbsent(
    question,
    () => _holdersBelow(dir.absolute, marker),
  );
}

/// Keyed by the pair, not by a joined string.
///
/// The joined form needed a separator no path can contain, which is NUL — and a
/// literal NUL makes the whole `.dart` file binary to every tool that decides
/// by scanning for one. `grep -I` skips such a file entirely, so this module —
/// the one that owns the monorepo's layout — returned no hits anywhere in the
/// repository for `notSubstateDirs`, `isSubstateDir`, `packageRootOf` or
/// `marker`. The code was correct and unfindable, which is the worse failure:
/// nothing reports it, and the next reader concludes the declaration is
/// missing.
///
/// A record key needs no separator, so there is nothing left to encode.
final _searched = <(String, String), List<Directory>>{};

/// How far below the origin a project is looked for — the same bound the editor
/// extension uses, covering `apps/<name>`, `packages/<name>` and one grouping
/// level above those.
const _searchDepth = 3;

/// Never descended into: build output, platform shells and dependency trees.
/// All are large and none can hold a project of ours.
const _skipDirs = {
  'build',
  'node_modules',
  'ios',
  'android',
  'macos',
  'windows',
  'linux',
  'web',
};

/// Directories under [from] that hold [marker], outermost first. A hit is not
/// descended into: its own packages are packages, not projects.
List<Directory> _holdersBelow(Directory from, String marker, [int depth = 0]) {
  if (File(p.join(from.path, marker)).existsSync()) {
    return [from];
  }
  if (depth >= _searchDepth) {
    return const [];
  }

  final List<FileSystemEntity> entries;
  try {
    entries = from.listSync(followLinks: false);
  } on FileSystemException {
    return const []; // unreadable — a permission or a race, not our business
  }

  return [
    for (final entry in entries.whereType<Directory>())
      if (!p.basename(entry.path).startsWith('.') &&
          !_skipDirs.contains(p.basename(entry.path)))
        ..._holdersBelow(entry, marker, depth + 1),
  ];
}

/// The resolved monorepo: its root plus the well-known package directories the
/// scaffolders write into. Resolved once (via [FrxWorkspace.locate]) and
/// passed down, so no
/// command re-walks the tree.
///
/// Also the home for the filesystem fact every command needs — which package a
/// file belongs to ([packageRootOf]) — so that rule lives here instead of being
/// copied into each command. Which files are generated is `isGenerated`'s, in
/// util, because the source index below this layer asks it too.
class FrxWorkspace {
  FrxWorkspace(this.root);

  factory FrxWorkspace.locate({String? startDir}) => FrxWorkspace(
    walkUpForMarker(
      startDir,
      marker,
      (origin) =>
          'Could not find the monorepo root (looking for "$marker") walking '
          'up from "$origin". Run this from inside the monorepo, or pass '
          '--root.',
    ),
  );

  final Directory root;

  /// The project's `.frxrc`, read from [root] the first time a check asks and
  /// held for the rest of the run.
  ///
  /// What the audit reads its silenced rules from. The runner applies the same
  /// file's flag defaults before a command starts, but it looks from the
  /// invocation directory, before any root is known — so it loads its own.
  late final config = FrxConfig.load(startDir: root.path);

  /// The marker that identifies the repo root — the same file `RoutesSource`
  /// keys on, so both agree on where the monorepo begins.
  ///
  /// Public because the editor needs it too, and used to carry its own copy:
  /// `ContractGen` emits it into the extension's generated constants rather
  /// than anyone keeping a fourth declaration in step by hand.
  static const marker = 'app/lib/navigation/app_router.dart';

  /// [path] relative to [root]: how a finding, a graph note or a generated doc
  /// names a project file, so it reads the same whichever directory frx was
  /// run from, `--root` or not.
  ///
  /// [posix] spells it with `/` for text that leaves this machine — a doc or
  /// contract that must read the same after a clone on another platform.
  String rel(String path, {bool posix = false}) {
    final relative = p.relative(path, from: root.path);
    return posix ? posixPath(relative) : relative;
  }

  Directory _dir(List<String> parts) =>
      Directory(p.joinAll([root.path, ...parts]));

  /// `<package>/lib` under [root].
  Directory libOf(String package) => _dir([package, 'lib']);

  /// The packages whose `lib/` holds a project's own source.
  ///
  /// Hoisted the moment a second check needed it, and widened at the same
  /// time: `storage` and `localization` ship in the template and were missing,
  /// so "every source file" meant five packages of seven.
  static const sourcePackages = [
    'business',
    'http_client',
    'ui',
    'app',
    'models',
    'storage',
    'localization',
  ];

  /// Each of [sourcePackages]' `lib/` that is there, with the package it
  /// belongs to — the tree a sweep over "every source file" walks.
  Iterable<({String package, Directory lib})> sourceLibs() sync* {
    for (final package in sourcePackages) {
      final lib = libOf(package);
      if (lib.existsSync()) {
        yield (package: package, lib: lib);
      }
    }
  }

  /// Every `.dart` file of the project's own source that somebody wrote: the
  /// `lib/` of each of [packages] (by default all of [sourcePackages]) that is
  /// there, and its `test/` too unless [tests] is off.
  ///
  /// The sweep the audit's import check, `remove`'s leftovers and `rename`
  /// each walk. Build_runner output is left out ([SourceIndex.filesUnder]
  /// asks `isGenerated`): nobody decided what it says, and the next build
  /// rewrites it. Listed through the index, so a run that sweeps twice walks
  /// once.
  Iterable<File> sourceFiles({
    bool tests = true,
    Iterable<String>? packages,
  }) sync* {
    for (final package in packages ?? sourcePackages) {
      for (final tree in ['lib', if (tests) 'test']) {
        yield* sourceIndex.filesUnder(_dir([package, tree]));
      }
    }
  }

  Directory get uiThemeExtensions => _dir(['ui', 'lib', 'theme', 'extensions']);
  Directory get uiPages => _dir(['ui', 'lib', 'pages']);
  Directory get uiLib => _dir(['ui', 'lib']);

  /// Directories under `ui/lib/` that hold widgets, at any depth, by their path
  /// under it with `/` between — `inputs`, `reader/composites` — sorted.
  ///
  /// Backs both `list-widget-dirs` and what `add-widget` says of a missing
  /// `--dir`, so the two never disagree about what exists. The list is a
  /// suggestion, not the allowed set: `--dir` also takes a name that does not
  /// exist yet, and creates it.
  ///
  /// Only folders that already contain a `.dart` file are offered. An empty
  /// folder is not an established home — offering `widgets/`, left behind by
  /// the old default, would keep steering new widgets into the folder nobody
  /// uses.
  List<String> widgetDirs() {
    final lib = uiLib;
    if (!lib.existsSync()) {
      return const [];
    }

    final names = <String>[];
    void visit(Directory dir, String name) {
      for (final e in dir.listSync().whereType<Directory>()) {
        final base = p.basename(e.path);
        if (base.startsWith('.') || notWidgetDirs.contains(base)) {
          continue;
        }
        final nested = name.isEmpty ? base : '$name/$base';
        if (e.listSync().whereType<File>().any(
          (f) => f.path.endsWith('.dart'),
        )) {
          names.add(nested);
        }
        visit(e, nested);
      }
    }

    visit(lib, '');
    return names..sort();
  }

  /// [path] as a path under `ui/lib/`: slashes one way, no `./`, and without
  /// the `ui/lib/` that comes along when it was copied out of a file listing.
  static String underUiLib(String path) {
    final clean = p.posix.normalize(path.replaceAll(p.windows.separator, '/'));
    const uiLib = 'ui/lib/';
    return clean.startsWith(uiLib) ? clean.substring(uiLib.length) : clean;
  }

  /// Folders under `ui/lib/` that are not widget homes: generated output, the
  /// theme layer, view-models, and `pages/` — a page is scaffolded by
  /// `add-page`, which also wires its route.
  ///
  /// Both a filter for [widgetDirs] and a guard for `add-widget --dir`: a
  /// folder that is not worth suggesting is not worth writing into either. At
  /// any depth: `console/models/` holds what the top one does.
  static const notWidgetDirs = {
    'theme',
    'models',
    'generated',
    'l10n',
    'pages',
  };

  /// Folders under `business/lib/redux/` that are not substates.
  ///
  /// The sibling of [notWidgetDirs], and it lives here for the same reason:
  /// "which folders under this directory are artifacts" is a fact about the
  /// monorepo's layout, not about whichever command asks first. It was spelled
  /// out three times — in `add-action`'s substate list, in `doctor`'s orphan
  /// scan, and again in TypeScript in the editor's "New here" menu — so a
  /// fourth kind of shared folder would have had to be found three times.
  static const notSubstateDirs = {'common', 'models', 'services'};

  /// The substate folder names, sorted. A directory under `redux/` that is not
  /// in [notSubstateDirs] and is not hidden.
  List<String> substateDirs() =>
      [for (final dir in substateDirsIn()) p.basename(dir.path)]..sort();

  /// The same folders as [substateDirs], as directories and unsorted.
  ///
  /// Split out because the graph reader wants the directories themselves and
  /// had grown its own copy of the rule to get them — `directoriesIn` plus
  /// `isSubstateDir`, spelled a second time, which is the duplication that
  /// consolidation was supposed to end. One statement, and both callers share
  /// the index's cached listing rather than walking `redux/` twice in a run
  /// that asks both.
  List<Directory> substateDirsIn() {
    final dir = businessRedux;
    if (!dir.existsSync()) {
      return const [];
    }

    return [
      for (final entry in sourceIndex.directoriesIn(dir))
        if (isSubstateDir(p.basename(entry.path))) entry,
    ];
  }

  /// Whether a folder name directly under `redux/` names a substate.
  static bool isSubstateDir(String name) =>
      !name.startsWith('.') && !notSubstateDirs.contains(name);

  Directory get appLib => _dir(['app', 'lib']);
  Directory get appConnectors => _dir(['app', 'lib', 'connectors']);
  Directory get businessLib => _dir(['business', 'lib']);
  Directory get businessRedux => _dir(['business', 'lib', 'redux']);
  Directory get businessServices =>
      _dir(['business', 'lib', 'redux', 'services']);
  Directory get httpApi => _dir(['http_client', 'lib', 'api']);
  Directory get modelsLib => _dir(['models', 'lib']);

  /// The selector facade beside `app_state.dart`. Named here so a command that
  /// already has a workspace does not have to locate `AppState` just to find
  /// the file sitting next to it.
  File get selectorsFile => File(p.join(businessRedux.path, 'selectors.dart'));

  /// The agent skills `update-skills` writes and `doctor` audits. Named once so
  /// the writer, the audit and the repair agree on where the tree lives.
  Directory get claudeSkills => _dir(['.claude', 'skills']);

  /// A package name is an identifier, so what is on the line past one is
  /// YAML's — the quotes of `name: "business"`, a trailing comment — and not
  /// part of the name.
  static final _pubspecName = RegExp(
    r'''^name:\s*['"]?([A-Za-z_][A-Za-z0-9_]*)''',
    multiLine: true,
  );

  /// The `name:` of the pubspec in [dir], or null when there is none to read.
  /// Read rather than assumed: `models` is what the template calls it, and a
  /// project that renamed the package is not wrong.
  static String? packageNameIn(Directory dir) {
    final pubspec = File(p.join(dir.path, 'pubspec.yaml'));
    if (!pubspec.existsSync()) {
      return null;
    }
    return _pubspecName.firstMatch(pubspec.readAsStringSync())?.group(1);
  }

  /// Package name → absolute `lib/` directory, for every one of
  /// [sourcePackages] that is there — what a `package:` URI into the project
  /// resolves against without a `package_config.json` to hand.
  Map<String, String> packageLibs() => {
    for (final (:package, :lib) in sourceLibs())
      packageNameIn(Directory(p.join(root.path, package))) ?? package: p
          .normalize(lib.absolute.path),
  };

  /// The [sourcePackages] that can see what [owners] declare, in
  /// [sourcePackages] order: each owner, and every package whose pubspec
  /// depends on one of them — directly, or through a package that does.
  ///
  /// What a sweep that rewrites references walks. Every package is too many:
  /// `models` and `http_client` cannot import `business`, so a rule for the
  /// slot a substate holds, or the route path a page derives, matched their
  /// own `theme` field and `@GET('/home')` endpoint and rewrote them. Only the
  /// owner is too few: `app` reads `business` without being it.
  ///
  /// Transitively, though Dart imports only a direct dependency: a package
  /// two steps away still reads a member through a type it is handed or a
  /// library re-exported to it, and a sweep that missed such a read left it
  /// naming the old one. Dependencies and dev dependencies both, since the
  /// sweep walks the tests too. A pubspec frx cannot read declares nothing.
  List<String> packagesSeeing(Iterable<String> owners) {
    final names = <String, String>{};
    final dependsOn = <String, Set<String>>{};
    for (final package in sourcePackages) {
      final dir = _dir([package]);
      names[package] = packageNameIn(dir) ?? package;
      dependsOn[package] = _dependencyNamesIn(dir);
    }

    final seeing = {...owners};
    for (var grew = true; grew;) {
      grew = false;
      for (final package in sourcePackages) {
        if (!seeing.contains(package) &&
            seeing.any((s) => dependsOn[package]!.contains(names[s]))) {
          seeing.add(package);
          grew = true;
        }
      }
    }
    return [
      for (final package in sourcePackages)
        if (seeing.contains(package)) package,
    ];
  }

  /// The package names [dir]'s pubspec depends on, dev dependencies included.
  static Set<String> _dependencyNamesIn(Directory dir) {
    try {
      return dependencyNames(pubspecIn(dir), const [
        'dependencies',
        'dev_dependencies',
      ]);
    } on YamlException {
      return const {};
    }
  }

  /// Walks up from [filePath] to the nearest directory containing a
  /// `pubspec.yaml` — the package root where build_runner must run. Falls back
  /// to the file's own directory if none is found.
  static String packageRootOf(String filePath) {
    final own = File(filePath).parent;
    return (nearestAncestorWith(own, 'pubspec.yaml') ?? own).path;
  }
}
