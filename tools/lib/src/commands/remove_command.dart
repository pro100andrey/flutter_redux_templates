import 'package:args/args.dart';

import '../model/removable_artifact.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import 'remove/field_removal.dart';
import 'remove/file_removal.dart';
import 'remove/leftovers.dart';
import 'remove/page_removal.dart';
import 'remove/removal.dart';
import 'remove/selector_removal.dart';
import 'remove/substate_removal.dart';
import 'substate_target.dart';
import 'target_resolver.dart';
import 'writing_command.dart';

/// Every kind `remove` takes, in the order `--kind` lists them.
///
/// The first four are found by what the project declares or asked for by
/// name; the rest are the file sets [RemovableResolver] finds on disk, each
/// carrying the [RemovableKind] it is.
enum RemoveKind {
  substate,
  page,
  field,
  selector,
  action(RemovableKind.action),
  model(RemovableKind.model),
  widget(RemovableKind.widget),
  connector(RemovableKind.connector),
  service(RemovableKind.service);

  const RemoveKind([this.files]);

  /// The file set this kind is, for the five that are one.
  final RemovableKind? files;
}

/// Removes an artifact: deletes its files and unwires whatever registered it —
/// the inverse of the `add-*` command that made it.
///
/// Destructive, so it previews the plan by default and only touches the disk
/// with `--apply`.
///
/// Two kinds of target, resolved differently on purpose. A substate and a page
/// are *wired*: they are found by what the project declares (an `AppState`
/// field, an `AppRouter` route) and removing one is mostly an unwiring job. The
/// rest — action, model, widget, connector, service — are file sets in known
/// places whose `add-*` wired nothing central, so they are found on disk and
/// removing one is about deleting the whole set: a widget's preview in the
/// mirror tree, a service's dispatcher beside it, a model's `.freezed.dart`.
///
/// That set is the reason this command grew. Across six traced builds the agent
/// reached for raw `rm` sixty-odd times — for actions, models and connectors it
/// could not ask `remove` for — and `rm` deletes the file it was given and
/// leaves the rest of the set behind.
///
/// Each kind's plan is under `remove/` — a mixin for the two that refuse a
/// bad `--state` as a usage error, which only a command can raise, and a
/// plain function for the rest; what is here is the surface — the options,
/// and deciding which kind the name is.
class RemoveCommand extends WritingCommand with SelectorRemoval, FieldRemoval {
  /// The name is looked up, not written: whatever the artifact is called
  /// already, it is called.
  @override
  bool get createsNames => false;

  @override
  String get name => 'remove';

  @override
  String get description =>
      'Remove an artifact: delete its files and unwire it (AST).';

  @override
  String get invocation => 'frx remove <name> [--kind <kind>] --apply';

  @override
  List<String> get aliases => ['rm'];

  /// Destructive: it previews unless told to `--apply`. See
  /// [WriteFlags.destructive] for what that makes of `--force`.
  @override
  WriteFlags get flags => const WriteFlags.destructive(
    applies: 'the removal (delete files + unwire)',
    diff: true,
    buildRunner: true,
  );

  @override
  void describeArgs(ArgParser parser) {
    parser
      ..addOption(
        'kind',
        abbr: 'k',
        allowed: [for (final k in RemoveKind.values) k.name],
        help: 'Force the target kind (default: auto-detect).',
      )
      // Only `action` and `field` can legitimately exist twice under one name,
      // because the substate folder is part of their address — and a field
      // named `value` is in every slice `add-substate` made with its default
      // kind. Every other kind lives in one directory, so a duplicate there is
      // a naming collision to fix rather than a target to disambiguate.
      ..addOption(
        'state',
        abbr: 's',
        help:
            'For --kind action / field: the substate that owns it, when the '
            'name is used under more than one.',
      );
  }

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async =>
      withLeftovers(_plan(repo, results), repo);

  Removal _plan(FrxWorkspace repo, ArgResults results) {
    // The folder `--state` names, spelled the way `add-action --state` spells
    // it: `forgotPassword` made `forgot_password/`, and was then looked for
    // as a folder called `forgotPassword`.
    final state = switch (results['state']) {
      final String raw => requireSubstate(raw).snake,
      _ => null,
    };
    final forced = switch (results['kind']) {
      final String kind => RemoveKind.values.byName(kind),
      _ => null,
    };
    // Each asked for only by the kinds that need it. A selector is read raw
    // (see below), so the name validator must not see it. A field lives
    // entirely in `business` and a file set wired nothing, so neither locates
    // the wiring sources: a project with no router can still lose a field or
    // delete a model.
    late final name = requireName(results);
    late final wiring = TargetResolver.of(repo);
    final onDisk = RemovableResolver(repo);

    final (kind, found) = forced == null
        ? _detect(repo, name, state, wiring, onDisk)
        : (forced, null);
    return switch (kind) {
      // The raw argument, not `requireName`: the address `graph` and `doctor`
      // print is `SelectTheme.isWaiting`, and the name validator rejects the
      // dot. Pasting what the tool just told you is the case worth
      // supporting, so [removeSelector] decides what it means.
      .selector => removeSelector(
        repo,
        requireArgs(results).single,
        state: state,
      ),
      .field => removeField(name, repo, state: state),
      .substate => removeSubstate(
        name,
        wiring.appState ??
            refuse('Could not locate app_state.dart to remove a substate.'),
        repo,
      ),
      .page => removePage(
        name,
        wiring.routes ??
            refuse('Could not locate app_router.dart to remove a page.'),
        repo,
      ),
      .action || .model || .widget || .connector || .service => removeFiles(
        found ?? _required(onDisk, kind.files!, name, state),
        repo,
      ),
    };
  }

  /// The [files] artifact [name] reaches, or null when there is none.
  ///
  /// A name that reaches more than one is a usage error rather than a miss:
  /// surfacing it beats reporting "nothing found" for a name that matched
  /// twice.
  RemovableArtifact? _lookUp(
    RemovableResolver onDisk,
    RemovableKind files,
    Casing name,
    String? state,
  ) => switch (onDisk.resolve(files, name, state: state)) {
    Found(:final artifact) => artifact,
    Blocked(:final reason) => throw AmbiguousName(reason),
    Missing() => null,
  };

  /// [_lookUp] for a kind `--kind` named, where a miss is the refusal.
  RemovableArtifact _required(
    RemovableResolver onDisk,
    RemovableKind files,
    Casing name,
    String? state,
  ) => switch (onDisk.resolve(files, name, state: state)) {
    Found(:final artifact) => artifact,
    Blocked(:final reason) => throw AmbiguousName(reason),
    Missing(:final reason) => refuse(reason),
  };

  /// The one kind [name] is, when `--kind` does not say — with the artifact
  /// already found, for a file set.
  ///
  /// Every kind is asked, because auto-detection has to see both worlds.
  /// Without the file sets, `remove ArchiveTask` reported "nothing named that
  /// is wired" for an action the project plainly had, and the reflex it
  /// taught was `rm` — which is the habit this command grew to replace.
  ///
  /// More than one answer is refused rather than ranked: an ambiguity
  /// resolved by a rule is still an ambiguity, and under `--apply` it is
  /// unrecoverable.
  (RemoveKind, RemovableArtifact?) _detect(
    FrxWorkspace repo,
    Casing name,
    String? state,
    TargetResolver wiring,
    RemovableResolver onDisk,
  ) {
    final owners = substatesWithField(repo, name.camel);
    final candidates = <(RemoveKind, RemovableArtifact?)>[
      if (wiring.isSubstate(name)) (.substate, null),
      if (wiring.isPage(name)) (.page, null),
      // A field is never *picked* here — it is asked for, see [FieldRemoval]
      // — but it does count as a collision. Without it,
      // `add-field log_in tags:String?` plus a `Tags` model made
      // `remove tags --apply` delete the model and never mention the field.
      if (owners.isNotEmpty) (.field, null),
      for (final kind in RemoveKind.values)
        if (kind.files case final files?)
          if (_lookUp(onDisk, files, name, state) case final artifact?)
            (kind, artifact),
    ];

    return switch (candidates) {
      [(.field, _)] || [] => refuse(_nothingToRemove(wiring, name, owners)),
      [final only] => only,
      _ => throw AmbiguousName(
        '"${name.pascal}" matches ${candidates.length} kinds '
        '(${candidates.map((c) => c.$1.name).join(', ')}). '
        'Disambiguate with --kind '
        '${candidates.map((c) => c.$1.name).join('|')}.',
      ),
    };
  }

  /// Why auto-detection found nothing to remove — and, when the name is a
  /// field, how to remove that instead.
  ///
  /// "Not a wired substate or page" is a true sentence about a name that is
  /// plainly *there* as a field, and the reflex it teaches is the hand edit
  /// that takes the field out and leaves everything wired to it.
  String _nothingToRemove(
    TargetResolver wiring,
    Casing name,
    List<Casing> owners,
  ) {
    final nothing = wiring.nothingWired(name);
    if (owners.isEmpty) {
      return nothing;
    }
    final owner = owners.length == 1
        ? 'substate "${owners.single.snake}"'
        : 'substates ${owners.map((o) => o.snake).join(', ')}';
    return '$nothing\n'
        '  "${name.camel}" is a field of $owner '
        '— remove it with `frx remove ${name.camel} --kind field'
        '${owners.length == 1 ? '' : ' --state <substate>'}`.';
  }
}
