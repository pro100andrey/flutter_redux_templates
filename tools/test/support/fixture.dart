import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/util/casing.dart';

import 'temp_tree.dart';

/// A fresh [Fixture] for every test in the enclosing group.
///
/// The `late Fixture fx` / `setUp` / `tearDown` triple thirty files spelled
/// out. One object for the whole group, pointed at a new tree before each
/// test, so a body reads `fx.read(…)` exactly as it did; touching it outside
/// a test fails the way the `late` variable did. The tree is deleted after
/// each test without a `tearDown` to write.
///
/// [format] off writes a `.frxrc` saying `"format": false`, which every
/// writing command honours the way it would a project's: no `dart format`
/// process per write. For suites that assert on what a splice wrote rather
/// than on how the formatter laid it out — a spawn per call was most of what
/// they cost. An explicit `--format` still wins, as it does for a project.
///
/// [bareStates] leaves each state its one field and nothing that reads it: for
/// a suite that takes the field out, which a member reading it refuses. The
/// facade then has a getter with no field behind it, and `doctor` says so.
Fixture useFixture({bool format = true, bool bareStates = false}) {
  final fx = Fixture._(bareStates: bareStates);
  setUp(() {
    fx._build();
    if (!format) {
      fx.put('.frxrc', '{"format": false}\n');
    }
  });
  return fx;
}

/// Builds a minimal-but-real fixture monorepo in a temp directory, mirroring
/// the shapes the AST sources parse (`app_state.dart`, `selectors.dart`,
/// `app_router.dart`) so tests exercise the same code paths as the live repo.
///
/// Usually reached through [useFixture]. [Fixture.create] makes one on the
/// spot, for a test that needs a second; either way the tree lives in a
/// [TempTree] and goes when the test does. [root] is the repo root to hand
/// commands via `--root`.
class Fixture {
  Fixture._({this.bareStates = false});

  /// Creates the fixture tree under a fresh temp dir, deleted at teardown.
  factory Fixture.create() => Fixture._().._build();

  /// See [useFixture].
  final bool bareStates;

  late TempTree _tree;

  Directory get root => _tree.root;

  /// Deletes the tree now rather than at teardown. Safe to call twice.
  void dispose() => _tree.dispose();

  /// Normalised, so a [relative] written with `/` compares equal to what the
  /// CLI reports on Windows, where `p.join` keeps the `/` and the CLI does not.
  String path(String relative) => _tree.path(relative);

  File file(String relative) => _tree.file(relative);

  String read(String relative) => _tree.read(relative);

  /// Writes [content] at [relative], creating the folders above it.
  File put(String relative, String content) => _tree.put(relative, content);

  void _build() {
    _tree = TempTree('frx_fixture_');
    _write();
  }

  void _write() {
    // --- workspace root ------------------------------------------------------
    // The fixture had no root pubspec, so it modelled a set of packages rather
    // than a workspace. `add-package` splices into the `workspace:` list, and a
    // fixture with no list to splice into would have failed for a reason the
    // real repo cannot have. The comment is here on purpose: the splice is a
    // `yaml_edit` edit precisely so prose like this survives it.
    put('pubspec.yaml', '''
name: frx_fixture
publish_to: none

environment:
  sdk: ^3.12.0

# Pub workspaces. Each listed directory holds a pubspec with
# `resolution: workspace`.
workspace:
  - models
  - http_client
  - ui
  - business
  - app
''');

    // --- business ------------------------------------------------------------
    put('business/pubspec.yaml', 'name: business\n');
    put('business/lib/redux/app_state.dart', _appState);
    put('business/lib/redux/selectors.dart', _selectors);

    // Two wired substates on disk, as real @freezed state classes so field /
    // selector edits have something to parse.
    for (final s in const ['connectivity', 'log_in']) {
      put('business/lib/redux/$s/models/${s}_state.dart', _stateModel(s));
    }

    // --- app -----------------------------------------------------------------
    // Its two dependencies declared, as the template's are: a sweep that
    // rewrites references reads the pubspecs to find which packages can see
    // `business` and `ui`, and with none declared `app` saw neither.
    put('app/pubspec.yaml', '''
name: app

dependencies:
  business:
    path: ../business
  ui:
    path: ../ui
''');
    put('app/lib/navigation/app_router.dart', _appRouter);
    for (final c in const ['log_in', 'home']) {
      put(
        'app/lib/connectors/${c}_page_connector.dart',
        '@RoutePage()\nclass ${_pascal(c)}PageConnector {}\n',
      );
    }

    // --- ui ------------------------------------------------------------------
    put('ui/pubspec.yaml', 'name: ui\n');
    for (final page in const ['log_in', 'home']) {
      put('ui/lib/pages/${page}_page.dart', '// $page page\n');
    }
    // Keep the widgets dir present for add-widget targets.
    put('ui/lib/widgets/.keep', '');

    // --- models / http_client (for add-model / add-retrofit targets) ---------
    put('models/pubspec.yaml', 'name: models\n');
    put('models/lib/.keep', '');
    put('http_client/pubspec.yaml', 'name: http_client\n');
    put('http_client/lib/api/.keep', '');
  }

  /// Deliberately the CLI's own [Casing], not a local reimplementation: this
  /// used to be a private `snake.split('_')…` that computed expected class
  /// names by a *different* algorithm than the code under test, so the two
  /// could disagree without a single test noticing.
  static String _pascal(String snake) => Casing.parse(snake).pascal;

  /// A real `@freezed` state class for substate [snake] (one nullable field),
  /// with the member its facade getter reads, so the fixture's own wiring is
  /// whole and a finding is what a test broke.
  String _stateModel(String snake) {
    final pascal = _pascal(snake);
    final getter = switch (snake) {
      'connectivity' => 'bool get isAvailable => value != null;',
      _ => 'String? get email => value;',
    };
    final member = bareStates
        ? ''
        : '\n  const ${pascal}State._();\n\n  $getter\n';
    return '''
import 'package:freezed_annotation/freezed_annotation.dart';

part '${snake}_state.freezed.dart';

@freezed
abstract class ${pascal}State with _\$${pascal}State {
  const factory ${pascal}State({String? value}) = _${pascal}State;
$member}
''';
  }

  // --- fixture sources (already dart-formatted) ------------------------------
  //
  // Exactly as `dart format` writes them, which e2e_test checks: its round
  // trips compare bytes, and a scaffolder formats the files it touches.

  static const _appState = r'''
import 'package:async_redux/async_redux.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'connectivity/models/connectivity_state.dart';
import 'log_in/models/log_in_state.dart';

export 'selectors.dart';

part 'app_state.freezed.dart';

@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    required ConnectivityState connectivity,
    required LogInState logIn,
    required Wait wait,
  }) = _AppState;

  factory AppState.initial() => const AppState(
    connectivity: ConnectivityState(),
    logIn: LogInState(),
    wait: Wait.empty,
  );
}
''';

  static const _selectors = '''
import 'app_state.dart';

mixin Selectors {
  AppState get state;

  SelectConnectivity get connectivity => SelectConnectivity(state);
  SelectLogIn get logIn => SelectLogIn(state);
}

extension type SelectConnectivity(AppState _state) {
  bool get isConnected => _state.connectivity.isAvailable;
}

extension type SelectLogIn(AppState _state) {
  String? get email => _state.logIn.email;
}
''';

  static const _appRouter = '''
import 'package:async_redux/async_redux.dart';
import 'package:auto_route/auto_route.dart';
import 'package:business/redux/app_state.dart';

import '../connectors/home_page_connector.dart';
import '../connectors/log_in_page_connector.dart';

part 'app_router.gr.dart';

@AutoRouterConfig(replaceInRouteName: 'PageConnector|Page,Route')
class AppRouter extends RootStackRouter {
  AppRouter(this._store);

  final Store<AppState> _store;

  @override
  List<AutoRouteGuard> get guards => [_AuthGuard(_store)];

  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: LogInRoute.page, path: '/log-in'),
    AutoRoute(page: HomeRoute.page, path: '/home'),
  ];
}

class _AuthGuard extends AutoRouteGuard {
  const _AuthGuard(this._store);

  final Store<AppState> _store;

  static const _authArea = {LogInRoute.name};

  @override
  void onNavigation(NavigationResolver resolver, StackRouter router) {
    resolver.next();
  }
}
''';
}

/// Runs the CLI as a subprocess. Returns the completed process result; [args]
/// are the CLI arguments (`--root <fixture>` is appended when not already set).
///
/// Prefer `runInProcess` from `in_process.dart` — since the console moved
/// behind a sink, a command test is a function call rather than a spawn, and a
/// spawn is ~0.3s. This stays for what only a process shows: the compiled
/// entrypoint end to end (`e2e_test.dart`), and the fidelity check in
/// `commands_test.dart` that runs both and requires the same bytes.
Future<ProcessResult> runFrx(Fixture fixture, List<String> args) async =>
    Process.run(
      'dart',
      [
        await _snapshot(),
        ...args,
        if (!args.contains('--root')) ...['--root', fixture.root.path],
      ],
      // Said outright: the default is the system encoding, which on Windows is
      // the console code page, and every `—` and `✗` the CLI wrote came back
      // as three characters of mojibake.
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );

/// Runs the CLI with `Directory.current` set to the fixture root (for commands
/// that resolve by cwd, like `__complete`). No `--root` is appended.
Future<ProcessResult> runFrxIn(Fixture fixture, List<String> args) async =>
    Process.run(
      'dart',
      [await _snapshot(), ...args],
      workingDirectory: fixture.root.path,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );

/// The CLI compiled to a kernel snapshot, built once and reused.
///
/// The suite shells out ~36 times, and `dart run bin/frx.dart` re-compiles the
/// CLI — `analyzer` and all — on every call: ~4.9s each, which is where the
/// wall-clock went. A kernel snapshot costs ~2.5s to build once and ~0.2s per
/// run. Kept under `.dart_tool/` (already ignored) and rebuilt whenever a
/// source file is newer than it, so a stale binary can never mask an edit.
Future<String>? _pending;
Future<String> _snapshot() => _pending ??= _buildSnapshot();

/// The path of that snapshot, for a test that has something else start the CLI
/// — an agent's hook, which finds it on `PATH`.
Future<String> frxSnapshot() => _snapshot();

Future<String> _buildSnapshot() async {
  final out = File(p.join('.dart_tool', 'frx_test', 'frx.dill')).absolute;
  if (!_isStale(out)) {
    return out.path;
  }

  out.parent.createSync(recursive: true);
  // Stage the build in a unique directory beside the target and rename it into
  // place. `dart test` runs suites as isolates of ONE process, so they share a
  // pid — a pid-tagged temp name is not unique, and concurrent builds would
  // clobber each other's output. `createTempSync` is unique by construction,
  // and staging next to the target keeps the rename on one filesystem.
  final stage = out.parent.createTempSync('build_');
  try {
    final tmp = File(p.join(stage.path, 'frx.dill'));
    final r = await Process.run('dart', [
      'compile',
      'kernel',
      File(p.join('bin', 'frx.dart')).absolute.path,
      '-o',
      tmp.path,
    ]);
    if (r.exitCode != 0) {
      throw StateError('could not compile the CLI for tests:\n${r.stderr}');
    }
    try {
      tmp.renameSync(out.path);
    } on FileSystemException {
      // Another suite's isolate landed its build first and is already running
      // a subprocess from it. POSIX swaps the directory entry underneath that
      // process; Windows refuses to replace a file something holds open, and
      // said "access is denied" for every test in the isolate that lost.
      // Same sources, same snapshot: theirs is as good as ours.
      if (_isStale(out)) {
        rethrow;
      }
    }
  } finally {
    if (stage.existsSync()) {
      stage.deleteSync(recursive: true);
    }
  }
  return out.path;
}

/// Whether [snapshot] is missing or older than any `lib/` or `bin/` source.
bool _isStale(File snapshot) {
  if (!snapshot.existsSync()) {
    return true;
  }
  final built = snapshot.lastModifiedSync();
  for (final dir in [Directory('lib'), Directory('bin')]) {
    if (!dir.existsSync()) {
      continue;
    }
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) {
        continue;
      }
      if (entity.lastModifiedSync().isAfter(built)) {
        return true;
      }
    }
  }
  return false;
}
