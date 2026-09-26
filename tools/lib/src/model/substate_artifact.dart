import 'dart:io';

import 'package:path/path.dart' as p;

import '../ast/field_rename.dart';
import '../util/casing.dart';
import 'selector_shape.dart';

/// The naming conventions of one AsyncRedux substate, derived from its name.
///
/// The single source of truth for "how a substate is spelled" — its field,
/// state type, selector type, folder, file paths and action class names. Every
/// command that reasons about a substate (add / remove / rename / doctor /
/// list) reads these here instead of re-deriving them by string interpolation.
class SubstateArtifact {
  const SubstateArtifact(this.name);

  factory SubstateArtifact.parse(String input) =>
      SubstateArtifact(Casing.parse(input));

  final Casing name;

  /// The `AppState` field, e.g. `logIn`.
  String get field => name.camel;

  /// The state class's name as words — `log in state` — which its class
  /// ([stateType]) and its file both render, so the two are one value.
  Casing get stateName => Casing([...name.words, 'state']);

  /// The state class / `AppState` field type, e.g. `LogInState`.
  String get stateType => stateName.pascal;

  /// The `Select<Pascal>` extension type in the selectors facade.
  String get selectorType => SelectorShape.typeFor(name.pascal);

  /// The slot this substate holds — its `AppState` field and its facade
  /// getter, both spelled [field] — as the [FieldRename] that finds where the
  /// rest of the app reads it: moved to [to]'s spelling by `rename`, and left
  /// where it is by `remove`, which only looks.
  FieldRename slot({SubstateArtifact? to}) => FieldRename(
    from: field,
    to: (to ?? this).field,
    ownerTypes: {stateType, selectorType},
  );

  /// The substate among [names] whose `Select<Pascal>` extension type is
  /// [type], or null when none of them owns it.
  ///
  /// The facade is where a selector's owner is *stated*: which substates its
  /// body reads is a different question (a composite reads several), so a
  /// reader that needs the owner asks the type name, not the edges.
  ///
  /// Each candidate is spelled forward and compared, never the type parsed
  /// back: a Pascal name does not say where its words break, so `SelectQAndA`
  /// read back as a slot `qandA` and `SelectYAxis` as `yaxis`, and every
  /// `qAndA.isWaiting` in the app was then missed. [names] are what a
  /// substate is known by — its folders, spelled with their breaks — and one
  /// that spells no substate (`_scratch`) is passed over.
  static SubstateArtifact? withSelectorType(
    String type,
    Iterable<String> names,
  ) {
    if (!SelectorShape.isSelectorType(type) ||
        SelectorShape.isFacadeSpine(type)) {
      return null;
    }
    for (final name in names) {
      try {
        final artifact = SubstateArtifact.parse(name);
        if (artifact.selectorType == type) {
          return artifact;
        }
      } on FormatException {
        continue;
      }
    }
    return null;
  }

  /// The domain action named after the substate (e.g. `ForgotPasswordAction`).
  String get actionClass => '${name.pascal}Action';

  /// The `table`-kind action pair, as action stems — `add log in`,
  /// `retrieve log in` — the way `add-action` names an action: the class is
  /// the stem and `Action`, the file the stem and `_action.dart`.
  Casing get addActionStem => Casing(['add', ...name.words]);
  Casing get retrieveActionStem => Casing(['retrieve', ...name.words]);

  String get addActionClass => '${addActionStem.pascal}Action';
  String get retrieveActionClass => '${retrieveActionStem.pascal}Action';

  /// The substate folder name under `business/lib/redux`.
  String get folder => name.snake;

  /// The state-model basename, `<snake>_state.dart`.
  String get _stateBasename => '${stateName.snake}.dart';

  /// The state-model import path, relative to the redux directory
  /// (`<snake>/models/<snake>_state.dart`) — how `AppState` imports it.
  String get stateImportPath => '$folder/models/$_stateBasename';

  /// The substate folder, absolute, under [reduxDir].
  Directory dir(Directory reduxDir) => Directory(p.join(reduxDir.path, folder));

  /// The state-model file, absolute, under [reduxDir].
  File stateFile(Directory reduxDir) =>
      File(p.join(reduxDir.path, folder, 'models', _stateBasename));

  /// The substate's `actions/` folder, absolute, under [reduxDir].
  Directory actionsDir(Directory reduxDir) => actionsDirIn(reduxDir, folder);

  /// The action file [stem] names in [actionsDir] — `<stem>_action.dart`, the
  /// spelling `add-action` writes and `remove` looks for.
  File actionFile(Directory reduxDir, String stem) =>
      actionFileIn(reduxDir, folder, stem);

  /// The action file [stem] names, relative to the redux directory — how
  /// `selectors.dart`, which sits there, imports it.
  String actionImportPath(String stem) =>
      '$folder/actions/${_actionBasename(stem)}';

  /// `<stem>_action.dart`: the one spelling of an action's file.
  static String _actionBasename(String stem) => '${stem}_action.dart';

  /// [actionsDir] for a substate known only by its [folder] — a name read off
  /// the disk, which is not put through [Casing] because the folder is what it
  /// is, spelled however it is.
  static Directory actionsDirIn(Directory reduxDir, String folder) =>
      Directory(p.join(reduxDir.path, folder, 'actions'));

  /// [actionFile] for a substate known only by its [folder].
  static File actionFileIn(Directory reduxDir, String folder, String stem) =>
      File(p.join(reduxDir.path, folder, 'actions', _actionBasename(stem)));

  /// [stateFile] for a substate known only by its [folder] — the file whose
  /// presence makes a folder under `redux/` a substate at all.
  static File stateFileIn(Directory reduxDir, String folder) =>
      File(p.join(reduxDir.path, folder, 'models', '${folder}_state.dart'));

  /// The frx-generated action file basenames this substate can carry, mapped to
  /// their equivalents under [to] — used by `rename` to move `<old>_state.dart`
  /// → `<new>_state.dart` etc. while leaving hand-written files untouched
  /// (their classes match no rename pattern, so file and class stay in step).
  Map<String, String> renamableBasenames(SubstateArtifact to) => {
    _stateBasename: to._stateBasename,
    _actionBasename(name.snake): _actionBasename(to.name.snake),
    _actionBasename(addActionStem.snake): _actionBasename(
      to.addActionStem.snake,
    ),
    _actionBasename(retrieveActionStem.snake): _actionBasename(
      to.retrieveActionStem.snake,
    ),
  };
}
