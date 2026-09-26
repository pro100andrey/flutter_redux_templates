import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:args/args.dart';
import 'package:path/path.dart' as p;

import '../ast/import_supply.dart' show declaredNamesIn;
import '../ast/source_index.dart';
import '../engine/build_step.dart';
import '../engine/changeset.dart';
import '../engine/write_path.dart';
import '../model/substate_artifact.dart';
import '../redux/app_state_source.dart';
import '../redux/selectors_source.dart';
import '../redux/store_source.dart';
import '../scaffold/artifact_templates.dart';
import '../scaffold/substate_scaffold.dart';
import '../util/dart_names.dart';
import '../util/generated_files.dart';
import '../workspace/frx_workspace.dart';
import 'wiring.dart';
import 'writing_command.dart';

/// Scaffolds a substate folder and wires it into `AppState` via AST.
///
/// This is the "smart" command: instead of the developer hand-editing
/// `app_state.dart` after generating files, the import, the factory field, and
/// the `initial()` entry are inserted automatically.
class AddSubstateCommand extends WritingCommand {
  @override
  String get name => 'add-substate';

  @override
  String get description =>
      'Scaffold an AsyncRedux substate and wire it into AppState (AST).';

  @override
  String get invocation => 'frx add-substate <name>';

  @override
  List<String> get aliases => ['as'];

  @override
  WriteFlags get flags => const WriteFlags(buildRunner: true);

  @override
  void describeArgs(ArgParser parser) {
    parser.addOption(
      'kind',
      abbr: 'k',
      allowed: ['value', 'search', 'table'],
      defaultsTo: 'value',
      help: 'Which substate flavour to scaffold.',
      allowedHelp: {
        'value': 'A single nullable `value` field + SetValueAction.',
        'search': 'A `query` string + `IList<int> view` + SetQueryAction.',
        'table': 'A byId `IMap` table + view + Add…/Retrieve… actions.',
      },
    );
  }

  /// What a substate's field sits beside: the members freezed gives
  /// `AppState`, the facade's own `state` getter its getter would join, and
  /// every member of the classes that facade is mixed into.
  static final Map<String, String> _taken = {
    ...DartNames.freezedMembers,
    for (final member in _reduxActionMembers)
      member: "async_redux's `ReduxAction.$member`, which every action has",
    for (final member in _vmFactoryMembers)
      member: "async_redux's `VmFactory.$member`, which every connector has",
    ArtifactTemplates.setterPayload:
        'the payload every setter action takes '
        '(`Set…Action.${ArtifactTemplates.setterPayload}`)',
    'state': "the Selectors mixin's `state` getter",
  };

  /// The public members of async_redux's `ReduxAction` (28.x), which the
  /// app's `Action` extends and mixes `Selectors` into.
  ///
  /// The substate's getter lands on `Selectors`, so it sits beside each of
  /// these in every action, and one of the same name overrides it with a
  /// different type: `add-substate store` is an invalid_override in every
  /// action the project has. Listed because the package is the project's
  /// dependency and not frx's, so there is nothing here to read them off.
  static const _reduxActionMembers = {
    'abortDispatch',
    'after',
    'before',
    'clearExceptionFor',
    'dispatch',
    'dispatchAll',
    'dispatchAndWait',
    'dispatchAndWaitAll',
    'dispatchAsync',
    'dispatchState',
    'dispatchSync',
    'disposeProp',
    'disposeProps',
    'exceptionFor',
    'initialState',
    'isFailed',
    'isSync',
    'isWaiting',
    'microtask',
    'prop',
    'reduce',
    'setProp',
    'setStore',
    'stateTimestamp',
    'status',
    'store',
    'waitAllActions',
    'waitCondition',
    'wrapError',
    'wrapReduce',
  };

  /// The same for async_redux's `VmFactory`, which each connector's `_Factory`
  /// extends `with Selectors`.
  static const _vmFactoryMembers = {
    'connector',
    'currentState',
    'fromStore',
    'getAndRemoveFirstError',
    'vm',
    'widget',
  };

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final name = requireName(
      results,
      taken: {..._taken, ..._actionMembersIn(repo)},
    );
    final force = results['force'] as bool;
    final kind = SubstateKind.parse(results['kind'] as String);
    final source = AppStateSource.of(repo);

    final a = SubstateArtifact(name);
    final substateDir = a.dir(source.reduxDir).path;
    final scaffold = SubstateScaffold(a, kind: kind);
    final files = scaffold.files(source.reduxDir);

    _refuseForeign(repo, source, a);

    // A real run's guard alone. A dry run still shows the plan — the engine's
    // collision guard marks the blocked lines, then refuses it with 70 as the
    // run would be refused.
    //
    // Guarded on the *directory*, not on the individual files the write engine
    // checks: a substate is regenerated as a unit, and `--force` here means
    // "replace the folder", which is why the plan below can delete it.
    final exists = Directory(substateDir).existsSync();
    // `--force` replaces a *substate*. A folder of that name that holds no
    // state file is something else — `add-substate common --force` deleted the
    // folder the base `Action` lives in, 161 errors — and no flag makes
    // deleting it what the user meant, so the refusal does not offer one.
    if (exists && !a.stateFile(source.reduxDir).existsSync()) {
      refuse(
        '${p.relative(substateDir)} exists and is not a substate (it has no '
        'models/${a.folder}_state.dart). frx will not replace it — pick '
        'another name.',
      );
    }
    if (!(results['dry-run'] as bool) && exists && !force) {
      refuse(
        '${p.relative(substateDir)} already exists. $kOverwriteHint',
      );
    }

    final wire = source.wireSubstate(
      field: a.field,
      type: a.stateType,
      importPath: a.stateImportPath,
    );

    // Wire the selectors into the `Select`/`Selectors` facade, when the project
    // has one. Skipped silently for projects without a `selectors.dart`.
    final selectors = SelectorsSource.beside(source.file);
    final selectorBlock = scaffold.selectorBlock();
    final selectorWire = selectors.exists
        ? selectors.wire(
            field: a.field,
            pascal: name.pascal,
            block: selectorBlock.block,
            imports: selectorBlock.imports,
            force: force,
          )
        : null;

    // The persistor's change log, when the project kept it: one line per
    // AppState field, feeding the `Δ …` the action logger prints. Opt-in like
    // the docs export — a project without the block gets no entry and no note.
    final store = StoreSource.of(repo);
    final storeWire = store.changed() == null
        ? null
        : store.wire(field: a.field);

    final wiring = [
      Wiring.of(
        'AppState',
        source.file,
        wire,
        skipped: 'field "${a.field}" already present — wiring skipped.',
      ),
      if (storeWire != null)
        Wiring.of(
          'Store',
          store.file,
          storeWire,
          skipped: 'change log already lists "${a.field}" — wiring skipped.',
        ),
      if (selectorWire != null)
        Wiring.of(
          'Selectors',
          selectors.file,
          selectorWire,
          skipped: '${a.selectorType} already present — wiring skipped.',
        ),
    ];

    return WritePlan(
      changes: Changeset([
        // With --force, regenerate the folder cleanly so files from a prior
        // kind don't linger (e.g. a value-kind `set_value_action.dart` when the
        // substate is re-scaffolded as a table). Deletes run first, so
        // declaring it alongside the writes is safe.
        if (force && exists) DeleteDirectory(substateDir),
        for (final entry in files.entries) WriteFile(entry.key, entry.value),
        ...wiring.edits,
      ]),
      header:
          'Substate "${name.pascal}"  '
          '(field: ${a.field}, type: ${a.stateType}, kind: ${kind.name})',
      narrate: wiring.narrate,
      build: (_) => BuildStep.build(
        FrxWorkspace.packageRootOf(source.file.path),
        nextHint: 'generate the freezed part for the new state',
      ),
    );
  }

  /// Refuses a name whose folder, field or classes already belong to
  /// something that is not this substate.
  ///
  /// Three ways to collide, each of which the scaffold used to write straight
  /// through:
  ///
  /// * the **folder** is one of `redux/`'s shared ones (`common`, `models`,
  ///   `services`) — the infrastructure every action and service imports;
  /// * the **field** is on `AppState` already and is not a substate —
  ///   `add-substate wait` said "field wait already present — wiring skipped",
  ///   then wrote a `SelectWait` over async_redux's `Wait` anyway;
  /// * a **class** it generates is declared by the Redux layer already —
  ///   `add-substate app` wrote a second `AppState`.
  void _refuseForeign(
    FrxWorkspace repo,
    AppStateSource source,
    SubstateArtifact a,
  ) {
    if (!FrxWorkspace.isSubstateDir(a.folder)) {
      refuse(
        "redux/${a.folder}/ is the Redux layer's shared folder, not a "
        'substate. Pick another name.',
      );
    }

    var wired = false;
    for (final existing in source.readSubstates()) {
      if (existing.field != a.field) {
        continue;
      }
      if (existing.type != a.stateType) {
        refuse(
          'AppState already has a field "${a.field}" '
          '(${existing.type}), which is not this substate. Pick another name.',
        );
      }
      wired = true;
    }

    final generated = {
      a.stateType,
      // The facade holds every substate's selector type, so a substate being
      // scaffolded again finds its own there.
      if (!wired) a.selectorType,
      a.actionClass,
      a.addActionClass,
      a.retrieveActionClass,
    };
    for (final (:file, :names) in _sharedDeclarations(source.reduxDir)) {
      final clash = names.intersection(generated);
      if (clash.isNotEmpty) {
        refuse(
          '${clash.first} is declared in ${p.relative(file.path)} already; a '
          'substate named "${a.folder}" would declare it again. Pick another '
          'name.',
        );
      }
    }
  }

  /// Every public member an action under `redux/` declares, each with the
  /// class that declares it: a payload field, a getter, a method, the base
  /// `Action`'s `deps` and `env`.
  ///
  /// The project's own half of what [_reduxActionMembers] lists for the
  /// package: the template's `SetLanguageAction` takes a `locale`, and a
  /// `locale` slice's getter would be overridden by it. An action is a class
  /// extending a `…Action`, or a mixin on one.
  static Map<String, String> _actionMembersIn(FrxWorkspace repo) {
    final reduxDir = repo.businessRedux;
    if (!reduxDir.existsSync()) {
      return const {};
    }
    final taken = <String, String>{};
    for (final file in sourceIndex.filesUnder(reduxDir)) {
      for (final declaration in sourceIndex.unitFor(file).declarations) {
        final (owner, members) = switch (declaration) {
          ClassDeclaration(:final namePart, :final extendsClause, :final body)
              when extendsClause?.superclass.name.lexeme.endsWith('Action') ??
                  false =>
            (namePart.typeName.lexeme, body.members),
          MixinDeclaration(:final name, :final onClause, :final body)
              when onClause?.superclassConstraints.any(
                    (t) => t.name.lexeme.endsWith('Action'),
                  ) ??
                  false =>
            (name.lexeme, body.members),
          _ => (null, const <ClassMember>[]),
        };
        for (final member in _memberNames(members)) {
          taken.putIfAbsent(
            member,
            () =>
                '`$owner.$member` (${repo.rel(file.path)}), which the '
                "slice's getter on Selectors would collide with",
          );
        }
      }
    }
    return taken;
  }

  /// The public names [members] declare.
  static Iterable<String> _memberNames(List<ClassMember> members) sync* {
    for (final member in members) {
      final names = switch (member) {
        FieldDeclaration(:final fields) => [
          for (final v in fields.variables) v.name.lexeme,
        ],
        MethodDeclaration(:final name) => [name.lexeme],
        _ => const <String>[],
      };
      yield* names.where((n) => !n.startsWith('_'));
    }
  }

  /// The names the Redux layer declares outside any substate: `AppState`,
  /// `Selectors`, the store's helpers, the shared `common/` and `models/`.
  static Iterable<({File file, Set<String> names})> _sharedDeclarations(
    Directory reduxDir,
  ) sync* {
    if (!reduxDir.existsSync()) {
      return;
    }
    for (final entry in reduxDir.listSync()) {
      final base = p.basename(entry.path);
      final files = switch (entry) {
        File() when base.endsWith('.dart') => [entry],
        Directory() when !FrxWorkspace.isSubstateDir(base) =>
          entry.listSync(recursive: true).whereType<File>(),
        _ => const <File>[],
      };
      for (final file in files) {
        if (file.path.endsWith('.dart') && !isGenerated(file.path)) {
          yield (
            file: file,
            names: declaredNamesIn(sourceIndex.unitFor(file)),
          );
        }
      }
    }
  }
}
