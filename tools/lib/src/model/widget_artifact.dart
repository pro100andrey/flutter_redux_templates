import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/declarations.dart';
import '../ast/source_index.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';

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

  /// The folder this kind usually lives in, named when `--dir` is missing.
  /// `view` has none: a card, a tile, a row and a header are all views.
  final String? homeDir;
}

/// The naming conventions of one widget in `ui`: its class and its file,
/// derived from the name it was given and the [WidgetKind] that builds it.
///
/// **The name stays a list of words from the argument to the file.** The class
/// is those words in Pascal case and the file the same words in snake case —
/// two renderings of one value, never one rendered from the other. Pascal case
/// cannot carry every word boundary: `ABTest` does not say where `a` ends and
/// `Step2Form` does not say where `2` does, so a file named by parsing the
/// class back would be `abtest.dart` and `step2_form.dart` — not the file
/// `add-model` writes for the same name, and a basename `remove` reads back
/// into a class that does not exist.
///
/// Read **forwards** by `add-widget` and **backwards** by `remove`, which tries
/// each kind's spelling of what it was handed, the way `ArtifactName` is read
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
  const LocatedWidget({
    required this.dir,
    required this.file,
    required this.className,
  });

  /// The widget [file] in [dir] of [repo], with its class read off the source.
  factory LocatedWidget.read(FrxWorkspace repo, String dir, String file) {
    final unit = sourceIndex.unitFor(File(p.join(repo.uiLib.path, dir, file)));
    return LocatedWidget(
      dir: dir,
      file: file,
      className: _widgetClassIn(unit, p.basenameWithoutExtension(file)),
    );
  }

  /// The widget folder under `ui/lib/`, e.g. `inputs` or `reader/composites`.
  final String dir;

  /// The basename, e.g. `pin_form_field.dart`.
  final String file;

  /// The widget class the file declares: what a connector constructs and what
  /// `remove` names.
  ///
  /// Read off the source rather than derived from [file], because the two
  /// need not agree: the template's `auth_from_container.dart` declares
  /// `AuthFormContainer`, and a connector built from the file name calls a
  /// class nobody wrote.
  final String className;

  /// How another package imports it, e.g.
  /// `package:ui/inputs/pin_form_field.dart`.
  String get import => 'package:ui/$dir/$file';

  /// The file as a message names it, from the repo root.
  String get shown => 'ui/lib/$dir/$file';

  /// The spelling [locateWidgetAt] takes for it: `inputs/pin_form_field`.
  String get path => '$dir/${p.basenameWithoutExtension(file)}';

  /// The file, absolute, in [repo].
  File fileIn(FrxWorkspace repo) =>
      File(p.normalize(p.join(repo.uiLib.path, dir, file)));

  /// The public widget class [unit] declares, for a file named [stem].
  ///
  /// A widget file may declare more than its widget — a view's render model,
  /// a `Segment` beside a `SegmentedControl` — so only a class extending a
  /// `…Widget` counts, and of those the one [WidgetArtifact] would have named
  /// the file after wins. With no such class, or several and none of them the
  /// conventional one, the convention is the answer: nothing in the file says
  /// better.
  static String _widgetClassIn(CompilationUnit unit, String stem) {
    String? conventional;
    try {
      conventional = Casing.parse(stem).pascal;
    } on FormatException {
      conventional = null;
    }
    final widgets = [
      for (final c in classesIn(unit))
        if (!Identifier.isPrivateName(c.namePart.typeName.lexeme) &&
            (c.extendsClause?.superclass.name.lexeme.endsWith('Widget') ??
                false))
          c.namePart.typeName.lexeme,
    ];
    if (widgets.length == 1 && !widgets.contains(conventional)) {
      return widgets.single;
    }
    return conventional ?? stem;
  }
}

/// Every widget file [name] can mean in [repo]: each [WidgetKind]'s spelling
/// of it, and each file whose widget class is [name] itself, in each folder
/// that holds widgets.
///
/// Every kind is tried because the caller is not told which one built it —
/// `-k field` turns `Pin` into `pin_form_field.dart`, so the name as typed
/// does not name the file. The class is tried because a file need not be named
/// after it: `AuthFormContainer` lives in `auth_from_container.dart`, and the
/// class is the name a reader has in front of them. Compared word for word, so
/// `XAxisLabel` and `x_axis_label` are one name however it was typed.
///
/// Every hit is returned, not the first, because what to do with two is the
/// caller's question and never this one's: `remove` deleting whichever came
/// first, or `add-connector` importing it, would be a silent wrong answer
/// where the right one is to ask — and [locateWidgetAt] is the answer a caller
/// can offer.
List<LocatedWidget> locateWidget(FrxWorkspace repo, Casing name) {
  final spellings = {
    for (final kind in WidgetKind.values) WidgetArtifact(name, kind).fileName,
  };
  return [
    for (final dir in repo.widgetDirs())
      for (final file in _dartFilesIn(repo, dir))
        if (LocatedWidget.read(repo, dir, file) case final found
            when spellings.contains(file) || _sameWords(found.className, name))
          found,
  ];
}

/// The widget at [path] — `containers/auth_from_container`, a folder under
/// `ui/lib/` and a file in it — or null when there is none.
///
/// The one spelling that cannot be ambiguous, for when a name is: `Pin` is
/// both a view's own class and the stem of `PinFormField`, so no name isolates
/// the view, and the same file name can sit in two folders. `.dart` and a
/// leading `ui/lib/` are accepted, since a path is what gets copied out of a
/// file listing.
LocatedWidget? locateWidgetAt(FrxWorkspace repo, String path) {
  final rest = FrxWorkspace.underUiLib(path);
  final dir = p.posix.dirname(rest);
  final base = p.posix.basename(rest);
  final file = base.endsWith('.dart') ? base : '$base.dart';
  // Out of the folders that hold widgets, so neither `pin` alone nor a path
  // that climbs out of `ui/lib/` names one.
  if (!repo.widgetDirs().contains(dir) ||
      !File(p.join(repo.uiLib.path, dir, file)).existsSync()) {
    return null;
  }
  return LocatedWidget.read(repo, dir, file);
}

/// The hand-written `.dart` files directly in `ui/lib/<dir>`, sorted.
List<String> _dartFilesIn(FrxWorkspace repo, String dir) => [
  for (final f in sourceIndex.filesUnder(
    Directory(p.join(repo.uiLib.path, dir)),
    recursive: false,
  ))
    p.basename(f.path),
]..sort();

/// Whether [className] is [name]'s words, whatever case each was written in.
bool _sameWords(String className, Casing name) {
  try {
    return Casing.parse(className).snake == name.snake;
  } on FormatException {
    return false;
  }
}
