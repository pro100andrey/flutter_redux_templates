import 'package:analyzer/dart/ast/ast.dart';

import 'declarations.dart';
import 'field_parameters.dart';
import 'vm_reader.dart';

/// One thing a widget's constructor takes, as whoever builds it must pass it.
class WidgetInput {
  const WidgetInput(
    this.field, {
    required this.positional,
    required this.handedUp,
  });

  final VmField field;

  /// Passed by its place, not by its name: `GuardsList(this.vm)`.
  final bool positional;

  /// `super.validator`: its type is written in the superclass, which is
  /// usually Flutter's, so nothing here says what it is.
  final bool handedUp;

  String get name => field.name;

  /// Whether the widget can be built without it, and it or its superclass says
  /// what then.
  bool get hasDefault =>
      field.defaultValue != null || (handedUp && !field.required);

  /// Whether what it takes is another widget, several, or what builds one.
  ///
  /// Judged from the written type, like [VmField.isCallback]: `Widget`,
  /// `PreferredSizeWidget`, a list of them, `Widget Function(int)`,
  /// `WidgetBuilder`.
  bool get isWidget => _widget.hasMatch(field.bareType);

  static final _widget = RegExp(
    r'^(?:(?:List|Iterable)<)?\w*Widget\??>?(?:$|\s+Function\b)'
    r'|^\w*WidgetBuilder$',
  );
}

/// What [cls] is built with through its unnamed constructor, in the order it
/// lists it and without the key — or null when that cannot be said from here.
///
/// It cannot for a widget with type parameters, whose types name a `T` that
/// only the caller can fill in, and for one with no unnamed generative
/// constructor, where which of the named ones to call is a choice.
///
/// [functionTypes] are the project's own names for callbacks.
List<WidgetInput>? widgetInputsOf(
  ClassDeclaration cls, {
  Set<String> functionTypes = const {},
}) {
  final constructor = generativeConstructorsOf(cls, named: false).firstOrNull;
  if (constructor == null || cls.namePart.typeParameters != null) {
    return null;
  }
  final declared = fieldTypesOf(cls);
  return [
    for (final param in constructor.parameters.parameters)
      if (param.name?.lexeme case final name? when name != 'key')
        WidgetInput(
          vmFieldOf(
            param,
            declared,
            name: _passedAs(name),
            functionTypes: functionTypes,
          ),
          positional: param.isPositional,
          handedUp: param is SuperFormalParameter && param.type == null,
        ),
  ];
}

/// A named parameter that sets a private field is passed without the `_`.
String _passedAs(String name) =>
    name.startsWith('_') ? name.substring(1) : name;

/// Whether [cls] can be built as a constant through its unnamed constructor.
bool isConstBuilt(ClassDeclaration cls) =>
    switch (cls.namePart) {
      PrimaryConstructorDeclaration(:final constKeyword, :final constructorName)
          when constructorName == null =>
        constKeyword != null,
      _ => false,
    } ||
    cls.body.members.whereType<ConstructorDeclaration>().any(
      (c) => c.name == null && c.constKeyword != null,
    );
