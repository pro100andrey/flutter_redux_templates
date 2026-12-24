import 'package:analyzer/dart/ast/token.dart';
import 'package:path/path.dart' as p;

import '../ast/source_index.dart';
import '../model/widget_artifact.dart';
import '../util/casing.dart';
import '../util/dart_names.dart';
import '../workspace/material_library.dart';

export '../model/widget_artifact.dart' show WidgetKind;

/// The one file a widget is made of.
///
/// Every name in it is [artifact]'s — the class, the render model, the label
/// — so the file `add-widget` writes and the one `remove` looks for are read
/// off the same object.
class WidgetScaffold {
  const WidgetScaffold(
    this.artifact, {
    required this.dir,
    this.material = MaterialLibrary.standalone,
  });

  final WidgetArtifact artifact;

  /// The folder under `ui/lib/`, e.g. `inputs` or `reader/composites`.
  final String dir;

  final MaterialLibrary material;

  WidgetKind get kind => artifact.kind;
  String get className => artifact.className;
  String get vmClassName => artifact.vmClassName;
  String get fileName => artifact.fileName;

  /// What the widget calls itself where it shows a label: `Pin`, not
  /// `PinFormField`.
  String get _label => artifact.stem.pascal;

  /// The value type of the view-model a `field`/`choice` takes. Generated as a
  /// nullable string — the common case, and a one-word edit otherwise.
  static const _valueType = 'String?';

  /// An import of `ui/lib/<target>/<file>` from the widget's own folder,
  /// however deep that is.
  String _sibling(String target, String file) =>
      p.posix.relative('$target/$file', from: dir);

  /// The class names [widget]'s body uses that it does not declare — the
  /// Flutter and `ui` classes it is built from — each with the kind that uses
  /// it.
  ///
  /// A widget named after one of them shadows it inside its own file:
  /// `add-widget text` wrote a `class Text` whose `build` returned
  /// `Text(vm.title, …)`, calling itself with arguments it does not take. Read
  /// off the rendered body rather than listed, so a template that starts using
  /// another class is covered the day it does.
  static Set<String> referencedClasses(WidgetKind kind) {
    // A name no template can contain, so every capitalised identifier left is
    // the template's own.
    final probe = WidgetScaffold(
      WidgetArtifact(Casing(const ['frx', 'probe']), kind),
      dir: 'probe',
    );
    final own = {probe.className, probe.vmClassName};
    final unit = parseText(probe.widget());
    return {
      for (Token token = unit.beginToken; !token.isEof; token = token.next!)
        if (token.type == TokenType.IDENTIFIER &&
            DartNames.isTypeLike(token.lexeme) &&
            !own.contains(token.lexeme))
          token.lexeme,
    };
  }

  String widget() => switch (kind) {
    WidgetKind.field => _fieldWidget(),
    WidgetKind.choice => _choiceWidget(),
    WidgetKind.action => _actionWidget(),
    WidgetKind.view => _viewWidget(),
    WidgetKind.container => _containerWidget(),
  };

  // --- widgets --------------------------------------------------------------

  String _fieldWidget() =>
      '''
import '${material.uri}';

import '${_sibling('models', 'value_changed.dart')}';
import '${_sibling('inputs', 'input_form_field.dart')}';

// TODO(frx): describe what this field asks for, and when to use it.
class $className extends StatelessWidget {
  const $className({required this.vm, super.key});

  final FieldVm<$_valueType> vm;

  @override
  Widget build(BuildContext context) => InputFormField(
    vm: vm,
    // TODO(frx): the label belongs in localization — S.of(context).
    labelText: '$_label',
  );
}
''';

  String _choiceWidget() =>
      '''
import '${material.uri}';

import '${_sibling('models', 'value_changed.dart')}';
import '${_sibling('inputs', 'choice_form_field.dart')}';

// TODO(frx): describe what this picks. Its items are data — the connector
// resolves their labels, where the locale and the domain live.
class $className extends StatelessWidget {
  const $className({required this.vm, super.key});

  final ChoiceVm<$_valueType> vm;

  @override
  Widget build(BuildContext context) => ChoiceFormField<$_valueType>(
    vm: vm,
    // TODO(frx): the label belongs in localization — S.of(context).
    labelText: '$_label',
  );
}
''';

  String _actionWidget() =>
      '''
import '${material.uri}';

import '${_sibling('buttons', 'button.dart')}';

// TODO(frx): describe what this action does.
class $className extends StatelessWidget {
  const $className({required this.onPressed, this.expand = false, super.key});

  /// Null disables the button; the theme dims it.
  final VoidCallback? onPressed;

  /// Stretch to the available width instead of hugging.
  final bool expand;

  @override
  Widget build(BuildContext context) => Button.primary(
    // TODO(frx): the label belongs in localization — S.of(context).
    label: '$_label',
    onPressed: onPressed,
    expand: expand,
  );
}
''';

  String _viewWidget() =>
      '''
import 'package:equatable/equatable.dart';
import '${material.uri}';

import '${_sibling('theme', 'spacing.dart')}';

/// What [$className] draws.
///
/// Pure data, so it is `const`-constructible and every field is in [props].
/// The tap handler is not here: what a tap means depends on where the widget is
/// placed, and a callback outside [props] would make two of these compare equal
/// while pointing at different rows.
///
/// [id] carries the identity the composer passes back to its own callback.
final class $vmClassName extends Equatable {
  const $vmClassName({required this.id, required this.title});

  final String id;
  final String title;

  @override
  List<Object?> get props => [id, title];
}

// TODO(frx): describe what this shows, and what composes it.
class $className extends StatelessWidget {
  const $className({required this.vm, this.onTap, super.key});

  final $vmClassName vm;

  /// The composer decides what a tap means — in a list, one handler keyed by
  /// [$vmClassName.id] rather than a closure per row.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    // TODO(frx): compose from the package's primitives.
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: Insets.md,
        child: Text(vm.title, style: theme.textTheme.titleSmall),
      ),
    );
  }
}
''';

  String _containerWidget() =>
      '''
import '${material.uri}';

import '${_sibling('theme', 'spacing.dart')}';

// TODO(frx): describe what this wraps, and what chrome it adds.
class $className extends StatelessWidget {
  const $className({required this.child, this.padding = Insets.md, super.key});

  final Widget child;

  /// Room around the content.
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) =>
      // TODO(frx): AppCard is the package's card treatment.
      Padding(padding: padding, child: child);
}
''';
}
