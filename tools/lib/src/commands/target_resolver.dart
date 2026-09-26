import 'dart:io';

import 'package:args/command_runner.dart';

import '../model/artifact_kind.dart';
import '../model/page_artifact.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../routing/routes_source.dart';
import '../util/casing.dart';
import '../util/exit_codes.dart';
import '../util/refusal.dart';
import '../workspace/frx_workspace.dart';

/// A name that reaches more than one artifact: a usage error, exit 64, whose
/// message is the whole of what is printed.
///
/// A plain usage error appends the command's usage text, which is right when
/// the command line was malformed and wrong here — the line was well formed,
/// the name is the problem, and the reason is the one thing to read. The
/// editor shows the last line of stderr, and for an ambiguous `rename` that
/// was `Run "frx help" to see global options.` instead of which kinds the
/// name matched.
class AmbiguousName extends UsageException {
  AmbiguousName(String message) : super(message, '');
}

/// The result of resolving a name to a [ArtifactKind]: either a [kind], or an
/// [error] message paired with the exit [code] the command should return —
/// [exitUsage] or [exitFailure].
class Resolution {
  const Resolution.resolved(this.kind) : error = null, code = 0;
  const Resolution.failure(this.error, this.code) : kind = null;

  final ArtifactKind? kind;
  final String? error;
  final int code;

  bool get ok => kind != null;
}

/// Locates the wiring sources and decides whether a name is a substate or a
/// page — the shared front half of `remove` and `rename`.
///
/// Each source is located independently (a repo missing one file can still
/// operate on the other kind); the sources are then exposed for the command's
/// own work while [resolve] answers the substate-vs-page question uniformly,
/// including the "matches both" ([exitUsage]) and "nothing wired"
/// ([exitFailure]) cases.
class TargetResolver {
  const TargetResolver(this.appState, this.routes, {this._origin});

  /// Locates both wiring sources from [root] (or the current directory),
  /// tolerating a missing one (its `locate` throws [FrxRefusal] → null).
  ///
  /// The one place that still *walks* for these files rather than taking them
  /// from a resolved workspace, and it is asking a different question: not
  /// "where is this file inside the monorepo I have" but "is there a project of
  /// either kind above me" — `which` and completion, which hold no workspace.
  /// A command that holds one uses [TargetResolver.of], which cannot answer
  /// with a file outside it.
  factory TargetResolver.locate(String? root) => TargetResolver(
    _tryLocate(() => AppStateSource.locate(startDir: root)),
    _tryLocate(() => RoutesSource.locate(startDir: root)),
    origin: root,
  );

  /// Both wiring sources of [repo], a workspace already resolved — what a
  /// writing command holds, and must act on.
  ///
  /// Not [TargetResolver.locate] from the same `--root`: each source walks up
  /// for its own marker, so in a project nested inside another — an `example/`
  /// with a router and no `AppState` of its own — the walk for `app_state.dart`
  /// climbed out of the root it had been handed, and `remove` deleted the
  /// outer project's substate folder and edited its `AppState`.
  factory TargetResolver.of(FrxWorkspace repo) {
    final routes = RoutesSource.of(repo);
    return TargetResolver(
      _tryLocate(() => AppStateSource.of(repo)),
      routes.file.existsSync() ? routes : null,
      origin: repo.root.path,
    );
  }

  final AppStateSource? appState;
  final RoutesSource? routes;

  /// The search origin (`--root` or the current directory) — surfaced in the
  /// "not inside a frx project" message.
  final String? _origin;

  static T? _tryLocate<T>(T Function() locate) {
    try {
      return locate();
    } on FrxRefusal {
      return null;
    }
  }

  /// True when a substate field of this name (with a `…State` type, so
  /// framework fields like `wait` are excluded) is composed into `AppState`.
  bool isSubstate(Casing name) {
    final field = SubstateArtifact(name).field;
    return appState != null &&
        appState!.readSubstates().any((s) => s.field == field && s.isSubstate);
  }

  /// True when a route of this name is registered in `AppRouter`.
  bool isPage(Casing name) {
    final routeType = PageArtifact(name).routeType;
    return routes != null &&
        routes!.readRoutes().any((r) => r.routeType == routeType);
  }

  /// Resolves [name] to a kind. [forced] (`--kind`, parsed by the command)
  /// overrides auto-detection; otherwise a name matching both kinds is
  /// ambiguous ([exitUsage]) and a name matching neither is not wired
  /// ([exitFailure]).
  Resolution resolve(Casing name, {ArtifactKind? forced}) {
    if (appState == null && routes == null) {
      return Resolution.failure(nothingWired(name), exitFailure);
    }
    if (forced != null) {
      return Resolution.resolved(forced);
    }

    return switch ((isSubstate(name), isPage(name))) {
      (true, true) => Resolution.failure(
        '"${name.pascal}" matches both a substate '
        '(${SubstateArtifact(name).field}) '
        'and a page (${PageArtifact(name).routeType}). '
        'Disambiguate with --kind substate|page.',
        exitUsage,
      ),
      (true, false) => const Resolution.resolved(ArtifactKind.substate),
      (false, true) => const Resolution.resolved(ArtifactKind.page),
      (false, false) => Resolution.failure(nothingWired(name), exitFailure),
    };
  }

  /// Why neither kind answers to [name]: there is no project here, or it
  /// declares no such field and no such route.
  ///
  /// Its own member because `remove` asks every kind at once and reaches the
  /// same dead end without going through [resolve].
  String nothingWired(Casing name) => appState == null && routes == null
      ? 'Not inside a frx project — found neither app_state.dart nor '
            'app_router.dart walking up from '
            '${_origin ?? Directory.current.path}.'
      : 'Nothing named "${name.pascal}" is wired — no substate field '
            '"${SubstateArtifact(name).field}" in AppState and no route '
            '"${PageArtifact(name).routeType}" in AppRouter. '
            '(Pass --kind to act on an orphan by name.)';
}
