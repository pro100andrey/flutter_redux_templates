import 'dart:io';

import 'package:path/path.dart' as p;

import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import 'artifact_name.dart' show ArtifactName;

/// The shapes a widget in the `ui` package comes in.
///
/// The kind decides two things at once: what the widget takes in and which
/// primitive it is built from. It is not a style — a widget that fits none of
/// these is a sign the package is missing a primitive.
enum WidgetKind {
  /// Takes a `FieldVm<T>`; wraps `InputFormField`.
  field(suffix: _formField, alsoStrips: _field, homeDir: 'inputs'),

  /// Takes a `ChoiceVm<T>`; wraps `ChoiceFormField`.
  ///
  /// **Shares [field]'s `FormField` suffix, so one name holds one of the two.**
  /// `add-widget Pin -k field` and `add-widget Pin -k choice` both mean
  /// `PinFormField` in `pin_form_field.dart`; the second is refused by the
  /// overwrite guard, naming both files, and `--force` replaces rather than
  /// merges. Nothing is corrupted and nothing is silent — but after the fact
  /// the file does not say which kind wrote it, and `remove` cannot either.
  ///
  /// Left as it is deliberately. Giving `choice` its own suffix would rename
  /// the class and the file in every project already built on this convention,
  /// which is a bigger decision than the collision costs: two widgets that both
  /// wrap a form field, under one name, is a naming problem the author is
  /// better placed to resolve than the scaffolder.
  choice(suffix: _formField, alsoStrips: _field, homeDir: 'inputs'),

  /// A labelled action; wraps `Button`.
  action(suffix: ['button'], homeDir: 'buttons'),

  /// Draws a render model. The model is pure data and the tap handler is a
  /// widget parameter — see the generated doc comment.
  view(suffix: []),

  /// Wraps other widgets; takes a `child`.
  container(suffix: [], homeDir: 'containers');

  const WidgetKind({required this.suffix, this.alsoStrips, this.homeDir});

  static const _formField = ['form', 'field'];
  static const _field = ['field'];

  /// The words this kind appends to a name to make its class —
  /// `['form', 'field']` → `PinFormField` — and, read backwards, the ones it
  /// strips from a name that already carries them. Empty for the kinds that
  /// add none.
  final List<String> suffix;

  /// A shorter spelling of [suffix] that is stripped too — `field`, the way
  /// the name is usually typed — but never appended.
  final List<String>? alsoStrips;

  /// The folder this kind usually lives in, offered first by completion.
  /// `view` has none: a card, a tile, a row and a header are all views.
  final String? homeDir;
}

/// The naming conventions of one widget in `ui`: its class and its file,
/// derived from the name it was given and the [WidgetKind] that builds it.
///
/// **The name stays a list of words from the argument to the file.** The class
/// is those words in Pascal case and the file the same words in snake case —
/// two renderings of one value, never one rendered from the other. Pascal case
/// cannot carry every word boundary: `XAxisLabel` does not say where `x` ends
/// and `Step2Form` does not say where `2` does, so a file named by parsing the
/// class back came out `xaxis_label.dart` and `step2_form.dart` — not the file
/// `add-model` writes for the same name, and a basename `remove` read back into
/// a class that does not exist.
///
/// Read **forwards** by `add-widget` and **backwards** by `remove`, which tries
/// each kind's spelling of what it was handed, the way [ArtifactName] is read
/// for the kinds with a single suffix.
class WidgetArtifact {
  /// A widget named by a user, for the [kind] that builds it.
  ///
  /// A suffix the kind adds back is dropped from what was typed, so `pin`,
  /// `pin_field` and `pin_form_field` with `-k field` are all `PinFormField`.
  /// Stripped once, here and nowhere else: a class derived by stripping again
  /// on one path and not the other is how `add-widget SubmitButtonButton`
  /// wrote `submit_button.dart` while `remove` looked for
  /// `submit_button_button.dart`.
  factory WidgetArtifact(Casing typed, WidgetKind kind) =>
      WidgetArtifact._(_stem(typed, kind), kind);

  const WidgetArtifact._(this.stem, this.kind);

  /// The name without the kind's suffix — `pin` for `PinFormField`. What the
  /// widget calls itself in the label it shows.
  final Casing stem;

  final WidgetKind kind;

  /// [stem] and the kind's suffix as one list of words: `pin form field`.
  Casing get name => Casing([...stem.words, ...kind.suffix]);

  /// `PinFormField`, `SubmitButton`, `ExerciseCard`.
  String get className => name.pascal;

  /// The render model a [WidgetKind.view] draws, e.g. `ExerciseCardVm`.
  String get vmClassName => '${className}Vm';

  /// `pin_form_field.dart`: the class's own words, in snake case.
  String get fileName => '${name.snake}.dart';

  /// Drops a suffix the kind is about to add back — the full one first, then
  /// the shorter `field` it also answers to. A name that *is* the suffix keeps
  /// it, since stripping would leave nothing to name the class after.
  static Casing _stem(Casing name, WidgetKind kind) =>
      name.withoutTrailing(kind.suffix) ??
      name.withoutTrailing(kind.alsoStrips ?? const []) ??
      name;
}

/// A widget file found under `ui/lib/`.
class LocatedWidget {
  const LocatedWidget({required this.dir, required this.file});

  /// The widget folder under `ui/lib/`, e.g. `inputs`.
  final String dir;

  /// The basename, e.g. `pin_form_field.dart`.
  final String file;

  /// The class the file holds, by the convention [WidgetArtifact] writes: the
  /// file is the class's words in snake case, so the words read back whole.
  String get className => Casing.parse(p.basenameWithoutExtension(file)).pascal;

  /// How another package imports it, e.g.
  /// `package:ui/inputs/pin_form_field.dart`.
  String get import => 'package:ui/$dir/$file';

  /// The file as a message names it, from the repo root.
  String get shown => 'ui/lib/$dir/$file';

  /// The file, absolute, in [repo].
  File fileIn(FrxWorkspace repo) => File(p.join(repo.uiLib.path, dir, file));
}

/// Every widget file [name] can mean in [repo]: each [WidgetKind]'s spelling
/// of it, in each folder that holds widgets.
///
/// Every kind is tried because the caller is not told which one built it —
/// `-k field` turns `Pin` into `pin_form_field.dart`, so the name as typed
/// does not name the file. And every hit is returned, not the first, because
/// what to do with two is the caller's question and never this one's: `remove`
/// deleting whichever came first, or `add-connector` importing it, would be a
/// silent wrong answer where the right one is to ask.
List<LocatedWidget> locateWidget(FrxWorkspace repo, Casing name) {
  final spellings = {
    for (final kind in WidgetKind.values) WidgetArtifact(name, kind).fileName,
  };
  return [
    for (final dir in repo.widgetDirs())
      for (final file in spellings)
        if (File(p.join(repo.uiLib.path, dir, file)).existsSync())
          LocatedWidget(dir: dir, file: file),
  ];
}
