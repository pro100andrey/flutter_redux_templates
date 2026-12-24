import '../ast/declarations.dart';
import '../ast/import_supply.dart';
import '../ast/source_index.dart';
import '../ast/widget_inputs.dart';
import '../model/widget_artifact.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';
import '../workspace/importable_package.dart';
import '../workspace/material_library.dart';
import '../workspace/type_imports.dart';
import 'artifact_templates.dart';

/// The `StoreConnector` over a dumb widget that exists in `ui`, with the
/// view-model that widget needs.
///
/// Read off the widget's constructor, because everything a connector repeats is
/// already said there: what the `_Vm` holds, what is passed on, and what is
/// compared. What it cannot say is where a value comes from, so `fromStore` is
/// left with a `TODO` per field — and with every field `required`, the analyzer
/// lists exactly the ones still missing.
class ConnectorScaffold {
  /// A connector called [name] over [widget], as the file of it in [repo] is
  /// written now.
  factory ConnectorScaffold.read(
    FrxWorkspace repo,
    Casing name,
    LocatedWidget widget,
  ) {
    final material = MaterialLibrary.of(repo.appLib.parent);
    final unit = sourceIndex.unitFor(widget.fileIn(repo));
    final cls = classNamed(unit, widget.className);
    final inputs = cls == null ? null : widgetInputsOf(cls);
    if (cls == null || inputs == null) {
      return ConnectorScaffold._(name, widget, material: material);
    }

    final names = {for (final input in inputs) input.field.name};
    // `vm` is what every widget calls its render model, and `vm.vm` says
    // nothing. That one is called after what is connected, unless the widget
    // already takes something of that name.
    String called(String input) =>
        input == 'vm' && !names.contains(name.camel) ? name.camel : input;
    final fields = [
      for (final input in inputs)
        if (!input.hasDefault && !input.isWidget)
          VmSlot(input, called(input.field.name)),
    ];
    final types = [for (final slot in fields) slot.input.field.type];
    final here = namesHandedOutBy(widget.fileIn(repo));
    final ui = ImportablePackage('ui', repo.uiLib);
    return ConnectorScaffold._(
      name,
      widget,
      material: material,
      inputs: inputs,
      fields: fields,
      isConst: isConstBuilt(cls),
      typeImports: {
        ...TypeImports.forAll(types),
        for (final type in types)
          for (final match in _typeName.allMatches(type))
            // A type of Flutter's is not in `ui` and comes with `material`.
            if (!here.contains(match[0])) ?ui.uriFor(match[0]!),
      },
    );
  }

  const ConnectorScaffold._(
    this.name,
    this.widget, {
    required this.material,
    this.inputs,
    this.fields = const [],
    this.typeImports = const {},
    this.isConst = false,
  });

  final Casing name;
  final LocatedWidget widget;
  final MaterialLibrary material;

  /// What the widget takes, or null when its constructor does not say it — see
  /// [widgetInputsOf].
  final List<WidgetInput>? inputs;

  /// The ones that go through the view-model.
  final List<VmSlot> fields;

  /// The imports the types of [fields] need beyond the widget's own file.
  final Set<String> typeImports;

  final bool isConst;

  static final _typeName = RegExp(r'\b[A-Z]\w*');

  String get className => '${name.pascal}Connector';

  /// The names of [fields], for the report.
  Iterable<String> get fieldNames => fields.map((f) => f.name);

  String source() {
    final imports = {
      'package:async_redux/async_redux.dart',
      'package:business/redux/app_state.dart',
      material.uri,
      widget.import,
      ...typeImports,
    }.toList()..sort();
    return '''
${[for (final uri in imports) "import '$uri';"].join('\n')}

class $className extends StatelessWidget {
  const $className({super.key});

${ArtifactTemplates.storeConnectorBuild(_built())}}
${ArtifactTemplates.viewModelSeam(className, fields: [for (final slot in fields) (name: slot.name, type: slot.input.field.type, compared: slot.compared, todo: slot.todo)])}''';
  }

  /// The widget, given what the view-model holds for it.
  String _built() {
    final inputs = this.inputs;
    if (inputs == null) {
      return '${widget.className}(\n'
          '      // TODO(frx): pass what ${widget.className} takes, from the '
          '_Vm.\n'
          '    )';
    }
    if (inputs.isEmpty) {
      return '${isConst ? 'const ' : ''}${widget.className}()';
    }

    final byInput = {for (final slot in fields) slot.input: slot};
    final passed = [
      for (final input in inputs)
        if (byInput[input] case final slot?)
          '${input.positional ? '' : '${input.field.name}: '}vm.${slot.name}',
    ];
    final notes = [
      for (final input in inputs)
        if (input.isWidget && !input.hasDefault)
          '// TODO(frx): ${input.field.name}, a widget to build here.',
      if (inputs.where((i) => i.hasDefault).map((i) => i.field.name)
          case final names when names.isNotEmpty)
        '// Left to its default: ${names.join(', ')}.',
    ];
    final inline = '${widget.className}(${passed.join(', ')})';
    if (notes.isEmpty &&
        '    builder: (context, vm) => $inline,'.length <= 80) {
      return inline;
    }
    return '${widget.className}(\n'
        '${[for (final argument in passed) '      $argument,\n'].join()}'
        '${[for (final note in notes) '      $note\n'].join()}'
        '    )';
  }
}

/// One field of the `_Vm`, and the widget's parameter it feeds.
class VmSlot {
  const VmSlot(this.input, this.name);

  final WidgetInput input;

  final String name;

  /// What stands for it in `equals:`, or null when nothing does.
  ///
  /// **Never the callback itself**: `fromStore` makes a new closure every time,
  /// so a view-model comparing one is unequal to itself, and the connector
  /// rebuilds on every dispatch in the app. Whether there *is* one is another
  /// matter when it may be null, because a button that does not react is drawn
  /// differently.
  String? get compared => !input.field.isCallback
      ? name
      : input.field.nullable
      ? '$name != null'
      : null;

  String get todo => input.field.isCallback
      ? '$name, dispatching an action.'
      : '$name, read with a selector.';
}
