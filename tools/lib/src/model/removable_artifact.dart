import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import 'artifact_files.dart';
import 'artifact_name.dart';
import 'substate_artifact.dart';
import 'widget_artifact.dart';

/// The artifacts `remove` can delete that are *file sets* rather than wiring.
///
/// A substate and a page are not here, and the split is the point. Those two
/// are registered somewhere — a field in `AppState`, a route in `AppRouter` —
/// so removing one is an unwiring problem, resolved through `TargetResolver`
/// from what the project declares. Everything in this enum is instead a set of
/// files in a known place, scaffolded by a command that wired nothing central,
/// and so resolved from the filesystem.
///
/// Keeping the two apart is why `ArtifactKind` did not grow: it is also the
/// input to `rename` and `which`, which ask "what does this class name
/// decompose to" — a question no member of this enum answers, because none of
/// them has a class name convention to read backwards.
///
/// What this buys over `rm`, which is what the traced runs reached for 60+
/// times across six builds: the *set*. A service is two files in a folder, and
/// a model leaves `.freezed.dart` and `.g.dart` siblings that do not compile
/// once their source is gone.
enum RemovableKind {
  /// `business/lib/redux/<substate>/actions/<snake>_action.dart` — one file,
  /// under whichever substate owns it.
  action,

  /// `models/lib/<snake>.dart`, plus its build_runner siblings. Covers
  /// `add-model` and `add-enum` alike: both write one file to the same
  /// directory, and from the outside a deleted freezed model and a deleted enum
  /// are the same job.
  model,

  /// `ui/lib/<dir>/<file>.dart` — one file.
  ///
  /// The basename is the widget's *class* in snake case, not the name it was
  /// scaffolded from: `-k field` turns `Pin` into `PinFormField`. Said here
  /// because the previous wording — `<snake>.dart` — is the derivation that
  /// made `remove` miss every widget whose kind adds a suffix.
  widget,

  /// `app/lib/connectors/<snake>_connector.dart` — one file.
  connector,

  /// `business/lib/redux/services/<snake>/` — the service and its dispatcher.
  service,
}

/// A located artifact: what would be deleted, and what the user should know.
class RemovableArtifact {
  // Not `const`: [className] defaults to [name] rendered, which a const
  // constructor cannot compute. Nothing constructs one as a constant.
  RemovableArtifact({
    required this.kind,
    required this.name,
    required this.header,
    required this.files,
    String? className,
    this.directories = const [],
    this.dangles,
  }) : className = className ?? name.pascal;

  final RemovableKind kind;

  /// The name as the user typed it.
  final Casing name;

  /// The class actually resolved, which is not always [name] spelled in Pascal.
  ///
  /// A widget's file is named after its class, so `remove Pin --kind widget`
  /// can resolve to `PinFormField`. The header said so and the closing line did
  /// not — one command reporting two different widgets, the second of them a
  /// class that does not exist.
  final String className;

  /// The plan's one-line title, e.g. `Action "ArchiveTaskAction → tasks"`.
  final String header;

  /// Files that exist and will be deleted.
  final List<String> files;

  /// Directories deleted whole — a service's folder.
  final List<String> directories;

  /// What is left dangling, in the closing note. `remove` deletes an artifact;
  /// it does not chase the code that referenced it — the same stance the
  /// substate path already takes.
  final String? dangles;
}

/// What [RemovableResolver.resolve] made of a name: the artifact, a refusal
/// to pick one, or nothing of that kind by that name.
sealed class RemovableLookup {
  const RemovableLookup();
}

/// The one artifact of that kind the name reaches.
final class Found extends RemovableLookup {
  const Found(this.artifact);

  final RemovableArtifact artifact;
}

/// A name the resolver will not answer for — more than one candidate, or a
/// match that belongs to a bigger artifact. [reason] names the way forward,
/// and the caller raises it as a usage error.
final class Blocked extends RemovableLookup {
  const Blocked(this.reason);

  final String reason;
}

/// Nothing of that kind carries the name.
///
/// [reason] says where the resolver looked — the same stems and files, not the
/// name re-derived. A bare "not found" leaves the user unable to tell a typo
/// from a wrong `--kind`.
final class Missing extends RemovableLookup {
  const Missing(this.reason);

  final String reason;
}

/// Resolves a name plus a [RemovableKind] to the files that make it up.
///
/// A name it will not answer for — matching under two substates, in two
/// widget folders, or naming a connector that belongs to a page — is
/// [Blocked] rather than guessed at, because picking one and deleting it is
/// not a recoverable mistake.
class RemovableResolver {
  const RemovableResolver(this.repo);

  final FrxWorkspace repo;

  RemovableLookup resolve(RemovableKind kind, Casing name, {String? state}) =>
      switch (kind) {
        .action => _action(name, state),
        .model => _model(name),
        .widget => _widget(name),
        .connector => _connector(name),
        .service => _service(name),
      };

  // --- action ----------------------------------------------------------------

  RemovableLookup _action(Casing name, String? state) {
    // `ArchiveTask` and `ArchiveTaskAction` name the same file — see
    // [ArtifactName], which `add-action` now reads too, so the two directions
    // are the same statement rather than two that happen to agree.
    final stem = ArtifactName.actionStem(name).snake;
    final snake = '${stem}_action';

    // Substate folder → the action file it holds, for the folders that do.
    final hits = <String, String>{};
    for (final dir in state != null ? [state] : repo.substateDirs()) {
      final file = SubstateArtifact.actionFileIn(repo.businessRedux, dir, stem);
      if (file.existsSync()) {
        hits[dir] = file.path;
      }
    }

    if (hits.isEmpty) {
      return Missing(
        'No action "${name.pascal}" under '
        '${state == null ? 'any substate' : 'substate "$state"'} '
        '(looked for $snake.dart in redux/*/actions/).',
      );
    }

    if (hits.length > 1) {
      return Blocked(
        '"${name.pascal}" names an action under ${hits.length} substates '
        '(${hits.keys.join(', ')}). Disambiguate with --state <substate>.',
      );
    }

    final className = _pascalOf(snake);
    final MapEntry(key: owner, value: file) = hits.entries.single;
    return Found(
      RemovableArtifact(
        kind: .action,
        name: name,
        className: className,
        header: 'Remove action "$className"  (substate: $owner)',
        files: [file],
        dangles:
            'anything that dispatched it no longer compiles — run '
            '`frx doctor` / `dart analyze`',
      ),
    );
  }

  // --- model / enum ----------------------------------------------------------

  RemovableLookup _model(Casing name) {
    final source = File(modelFile(repo, name));
    if (!source.existsSync()) {
      return Missing(
        'No model or enum "${name.pascal}" — '
        '${repo.rel(source.path)} does not exist.',
      );
    }

    // The generated siblings go with it. Left behind they are the worse half of
    // the failure: `task.freezed.dart` still `part of 'task.dart'`, so the
    // package stops compiling on a file the user never wrote and did not
    // delete.
    final generated = modelGeneratedFiles(repo, name);

    return Found(
      RemovableArtifact(
        kind: .model,
        name: name,
        header: 'Remove model "${name.pascal}"',
        files: [source.path, ...generated],
        dangles:
            'code that imported it no longer compiles — run `frx doctor` / '
            '`dart analyze`',
      ),
    );
  }

  // --- widget ----------------------------------------------------------------

  /// The backward read of [WidgetArtifact.fileName], through [locateWidget] —
  /// the lookup `add-connector` asks too, so the widget a connector builds and
  /// the one `remove` deletes are found by one rule.
  ///
  /// A widget's file is named after its *class*, not after the argument:
  /// `-k field` turns `Pin` into `PinFormField` and writes
  /// `pin_form_field.dart`. So the name the user types does not name the file,
  /// and looking for `<typed>.dart` found nothing for exactly the kinds that
  /// rename — measured: `add-widget Pin --dir inputs -k field` then
  /// `remove Pin --kind widget` exited 70.
  RemovableLookup _widget(Casing name) {
    final hits = locateWidget(repo, name);

    if (hits.isEmpty) {
      return Missing(
        'No widget "${name.pascal}" — no ${name.snake}.dart in any ui/lib '
        'widget folder.',
      );
    }

    if (hits.length > 1) {
      // **Refuse. Do not prefer the straight spelling.**
      //
      // Preferring it looked like the narrower reading of the same input and
      // was a silent wrong deletion: with a hand-written `pin.dart` already
      // there, `add-widget Pin -k field` writes `pin_form_field.dart`, and
      // `remove Pin --kind widget --apply` then deleted `pin.dart` — a
      // different widget from the one that same name had just created, which
      // is exactly the round-trip property this resolver is under test for.
      // An ambiguity resolved by a rule is still an ambiguity; under `--apply`
      // it is unrecoverable.
      //
      // Each candidate is named with the class that reaches it *and* its path,
      // because one of them may not be reachable by name at all: `Pin` is both
      // the view's own class and the stem of `PinFormField`, so no spelling
      // isolates the view. Saying so is the honest answer — the way out is to
      // rename one of them or delete the file.
      final named = [for (final h in hits) '${h.className} (${h.shown})']
        ..sort();
      return Blocked(
        '"${name.pascal}" names ${hits.length} widgets — '
        '${named.join(', ')}. '
        'Re-run with the class of the one you mean. If that is the name you '
        'just typed, it is also the stem of the other, so nothing tells them '
        'apart: rename one, or delete the file directly.',
      );
    }

    final hit = hits.single;
    // The class, read back off the file that was found — so the report names
    // what is being deleted rather than what was typed.
    final className = hit.className;

    return Found(
      RemovableArtifact(
        kind: .widget,
        name: name,
        className: className,
        header: 'Remove widget "$className"  (ui/lib/${hit.dir})',
        files: [hit.fileIn(repo).path],
        dangles: 'anything that built it no longer compiles',
      ),
    );
  }

  // --- connector -------------------------------------------------------------

  RemovableLookup _connector(Casing name) {
    final snake = '${ArtifactName.connectorStem(name).snake}_connector';
    final file = File(connectorFile(repo, name));
    if (!file.existsSync()) {
      return Missing(
        'No connector "${name.pascal}" — '
        '${repo.rel(file.path)} does not exist.',
      );
    }

    // A page's connector is half of the page, not a connector of its own:
    // `add-page` writes both and registers the route against this file.
    // Deleting it alone leaves a route pointing at nothing — and the two are
    // told apart by the name, since `add-page` writes
    // `<name>_page_connector.dart` where `add-connector` writes
    // `<name>_connector.dart`.
    //
    // Caught by `remove HomePage`, which auto-detection resolved here and would
    // have silently orphaned the page: the page's own canonical name is `Home`,
    // so the substate/page resolver did not recognise `HomePage` and raised no
    // ambiguity.
    if (snake.endsWith('_page_connector')) {
      final page = snake.substring(0, snake.length - '_page_connector'.length);
      return Blocked(
        '"${_pascalOf(snake)}" is the connector of page "$page", not a '
        'standalone connector — removing it alone would leave the route '
        'pointing at nothing. Remove the page instead: '
        'frx remove $page --kind page.',
      );
    }

    return Found(
      RemovableArtifact(
        kind: .connector,
        name: name,
        className: _pascalOf(snake),
        header: 'Remove connector "${_pascalOf(snake)}"',
        files: [file.path],
        dangles: 'the route or widget that referenced it no longer compiles',
      ),
    );
  }

  // --- service ---------------------------------------------------------------

  RemovableLookup _service(Casing name) {
    final stem = ArtifactName.serviceStem(name);
    final dir = serviceDir(repo, name);
    if (!dir.existsSync()) {
      return Missing(
        'No service "${name.pascal}" — '
        '${repo.rel(dir.path)}${p.separator} does not exist.',
      );
    }

    final held =
        dir.listSync().whereType<File>().map((f) => repo.rel(f.path)).toList()
          ..sort();

    return Found(
      RemovableArtifact(
        kind: .service,
        name: name,
        className: '${stem.pascal}Service',
        header:
            'Remove service "${stem.pascal}Service"  (${held.length} file(s))',
        files: const [],
        directories: [dir.path],
        // `add-service` does not write `dependencies.dart` either — the field
        // that constructs the service is hand-written, so removal stays
        // symmetric and points at it instead of editing it. Naming the file is
        // the whole value: it is the one place the project will not compile
        // from.
        dangles:
            'business/lib/dependencies.dart still constructs it — drop its '
            'field and import',
      ),
    );
  }

  static String _pascalOf(String snake) => Casing.parse(snake).pascal;
}
