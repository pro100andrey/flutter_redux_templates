import '../ast/declarations.dart';
import '../ast/function_types.dart';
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
    final inputs = cls == null
        ? null
        : widgetInputsOf(
            cls,
            functionTypes: functionTypesIn(repo.sourceFiles(tests: false)),
          );
    if (cls == null || inputs == null) {
      return ConnectorScaffold._(name, widget, material: material);
    }

    final names = {for (final input in inputs) input.name};
    // `vm` is what every widget calls its render model, and `vm.vm` says
    // nothing. That one is called after what is connected, unless the widget
    // already takes something of that name.
    String called(String input) =>
        input == 'vm' && !names.contains(name.camel) ? name.camel : input;

    final fields = <VmSlot>[];
    final built = <WidgetInput>[];
    final left = <WidgetInput>[];
    for (final (index, input) in inputs.indexed) {
      // A place cannot be skipped: with a later one still to fill, the default
      // before it has to be given up, or the value lands one place to the left.
      final skippable =
          input.hasDefault &&
          !(input.positional &&
              inputs
                  .skip(index + 1)
                  .any((later) => later.positional && !later.hasDefault));
      if (skippable) {
        left.add(input);
      } else if (input.isWidget || input.handedUp) {
        built.add(input);
      } else {
        fields.add(
          VmSlot(
            input,
            called(input.name),
            behind: input.positional
                ? built.where((i) => i.positional).firstOrNull
                : null,
          ),
        );
      }
    }

    final types = [for (final slot in fields) slot.input.field.type];
    return ConnectorScaffold._(
      name,
      widget,
      material: material,
      isRead: true,
      fields: fields,
      built: built,
      left: left,
      isConst: isConstBuilt(cls),
      typeImports: _importsFor(repo, widget, types),
    );
  }

  const ConnectorScaffold._(
    this.name,
    this.widget, {
    required this.material,
    this.isRead = false,
    this.fields = const [],
    this.built = const [],
    this.left = const [],
    this.typeImports = const {},
    this.isConst = false,
  });

  final Casing name;
  final LocatedWidget widget;
  final MaterialLibrary material;

  /// Whether the widget's constructor says what it takes — see
  /// [widgetInputsOf]. When it does not, all of it is left to the author.
  final bool isRead;

  /// What goes through the view-model.
  final List<VmSlot> fields;

  /// What the author writes in the builder: a widget is built there and not
  /// held in a view-model, and what the superclass takes has a type that cannot
  /// be read from here.
  final List<WidgetInput> built;

  /// What keeps the widget's own default.
  final List<WidgetInput> left;

  /// The imports the types of [fields] need beyond the widget's own file.
  final Set<String> typeImports;

  final bool isConst;

  /// What [types] need imported when the file of [widget] already is: from `ui`
  /// where it declares them, and as the widget itself imports them otherwise.
  static Set<String> _importsFor(
    FrxWorkspace repo,
    LocatedWidget widget,
    List<String> types,
  ) {
    final file = widget.fileIn(repo);
    final here = namesHandedOutBy(file);
    final ui = ImportablePackage('ui', repo.uiLib);
    final imports = {...TypeImports.forAll(types)};
    final elsewhere = <String>{};
    for (final type in types) {
      for (final match in _typeName.allMatches(type)) {
        final typeName = match[0]!;
        if (here.contains(typeName)) {
          continue;
        }
        if (ui.uriFor(typeName) case final uri?) {
          imports.add(uri);
        } else {
          elsewhere.add(typeName);
        }
      }
    }
    return imports..addAll(importsSupplying(file, elsewhere));
  }

  static final _typeName = RegExp(r'\b[A-Z]\w*');

  String get className => '${name.pascal}Connector';

  /// What is left to the author, a line for each place it is in.
  List<String> get leftToDo {
    final names = fields.map((f) => f.name).join(', ');
    final come = fields.length == 1 ? 'comes' : 'come';
    return [
      if (!isRead) 'in the builder: what ${widget.className} takes',
      if (fields.isNotEmpty) 'in fromStore: where $names $come from',
      if (built.isNotEmpty)
        'in the builder: ${built.map((i) => i.name).join(', ')}',
    ];
  }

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
    if (!isRead) {
      return '${widget.className}(\n'
          '      // TODO(frx): pass what ${widget.className} takes, from the '
          '_Vm.\n'
          '    )';
    }

    final lines = [
      for (final slot in fields)
        if (slot.behind == null) '${slot.argument},',
      for (final input in built) '// TODO(frx): ${_todoFor(input)}.',
      if (left.isNotEmpty)
        '// Left to its default: ${left.map((i) => i.name).join(', ')}.',
    ];
    final isConstant = isConst && fields.isEmpty && built.isEmpty;
    final call = '${isConstant ? 'const ' : ''}${widget.className}';
    if (built.isEmpty && left.isEmpty) {
      final inline = '$call(${fields.map((f) => f.argument).join(', ')})';
      if ('    builder: (context, vm) => $inline,'.length <= 80) {
        return inline;
      }
    }
    return '$call(\n${lines.map((line) => '      $line\n').join()}    )';
  }

  String _todoFor(WidgetInput input) {
    final what = input.isWidget
        ? 'a widget to build here'
        : 'which its superclass takes';
    final after = [
      for (final slot in fields)
        if (slot.behind == input) slot.argument,
    ];
    return [
      input.name,
      what,
      if (after.isNotEmpty) 'then ${after.join(', ')}',
    ].join(', ');
  }
}

/// One field of the `_Vm`, and the widget's parameter it feeds.
class VmSlot {
  const VmSlot(this.input, this.name, {this.behind});

  final WidgetInput input;

  final String name;

  /// The place before this one that the author has still to fill. Passed now,
  /// the value would move into it, so its `TODO` names this one instead.
  final WidgetInput? behind;

  /// As the builder passes it.
  String get argument => '${input.positional ? '' : '${input.name}: '}vm.$name';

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
