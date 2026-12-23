import 'dart:io';

import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import '../ast/ast_edit.dart';
import '../ast/construction.dart';
import '../ast/declarations.dart';
import '../ast/field_parameters.dart';
import '../ast/function_bodies.dart';
import '../ast/import_edits.dart';
import '../ast/source_index.dart';
import '../util/refusal.dart';

/// One argument the destination route takes — `id` of type `int`.
class NavParam {
  const NavParam(this.name, this.type);

  final String name;
  final String type;
}

/// Reads and edits a page connector and its dumb page to add a navigation hop.
///
/// A hop is not one edit but five, spread over two packages: the callback in
/// `_Vm`, the `dispatch(GoAction.push(...))` that fills it, the argument handed
/// down in `builder:`, and the parameter plus field on the page itself. Doing
/// four of them leaves code that does not compile, which is why they live in
/// one place rather than in the command.
///
/// Both files are read through [sourceIndex], strictly, like every other
/// editor's: a hop spliced into a tree recovered from broken source lands at
/// offsets that describe some other file.
class NavSource {
  const NavSource({required this.connector, required this.page});

  /// The connector of the page the hop starts from.
  final File connector;

  /// That page's dumb widget, in `ui`.
  final File page;

  /// The route's parameters, read from the destination connector's fields —
  /// `final int id;` next to a `this.id` constructor parameter.
  ///
  /// Read from the connector rather than from the `:id` segments of the route
  /// path: the path says a parameter exists, only the field says its type.
  static List<NavParam> paramsOf(File connector) {
    if (!connector.existsSync()) {
      return const [];
    }
    for (final d in classesIn(sourceIndex.unitFor(connector))) {
      if (!d.namePart.typeName.lexeme.endsWith('Connector')) {
        continue;
      }
      // Only what the constructor binds as `this.<name>`, in the order it
      // takes them. Every field would sweep up anything the connector holds
      // for itself — a controller, a cached value — and hand it to a route
      // constructor that does not accept it.
      final types = fieldTypesOf(d);
      return [
        for (final c in generativeConstructorsOf(d))
          for (final param in c.parameters.parameters)
            if (setsField(param))
              if (types[param.name!.lexeme] case final type?)
                NavParam(param.name!.lexeme, type),
      ];
    }
    return const [];
  }

  /// Wires the hop into the *source* connector: the `_Vm` callback, the
  /// dispatch that fills it, the argument passed to the page, and the two
  /// imports the route and `GoAction` need.
  ///
  /// The callback takes one argument per route parameter in [params] and
  /// hands each on by name — `(id) => … ItemRoute(id: id)`.
  ///
  /// [navigation] is `app/lib/navigation/` as the connector reaches it: one
  /// folder up from where `add-page` writes it, one more for a connector moved
  /// into a subfolder.
  Edited wireConnector({
    required String callback,
    required String routeType,
    required String method,
    required List<NavParam> params,
    required String pageClass,
    String navigation = '../navigation',
  }) {
    final (source: content, :unit) = sourceIndex.snapshotToEdit(connector);
    final changes = <String>[];

    final vm = classNamed(unit, '_Vm');
    final factory = classNamed(unit, '_Factory');
    if (vm == null || factory == null) {
      throw const FrxRefusal(
        'the connector has no `_Vm`/`_Factory` pair — it was not written by '
        'frx, so where the callback goes is a guess',
      );
    }
    if (declaresField(vm, callback)) {
      return Edited.nothing(content);
    }

    final signature = _signature(params);
    final edits = <Edit>[];

    // `_Vm({required this.onTapItem, …})` plus the field it initialises.
    final ctor = _constructor(vm);
    if (ctor == null) {
      throw const FrxRefusal('`_Vm` has no constructor to add the callback to');
    }
    edits.addAll(_addField(vm, ctor, signature, callback));
    changes.add('_Vm.$callback ($signature)');

    // `_Vm fromStore() => _Vm(onTapItem: (id) => dispatch(…))`.
    final created = _vmCreation(factory);
    if (created == null) {
      throw const FrxRefusal(
        '`_Factory.fromStore` does not return a `_Vm(...)`',
      );
    }
    final names = _argumentNames(params, routeType);
    final lambda = names.join(', ');
    final args = [
      for (final (i, param) in params.indexed) '${param.name}: ${names[i]}',
    ].join(', ');
    // `const` exactly when the route takes nothing. `pro_lints` turns on
    // `prefer_const_constructors`, so a scaffolded
    // `GoAction.push(TasksRoute())` was code this repository's own analyzer
    // refuses — and with arguments the keyword would be wrong, so it cannot
    // simply always be there.
    final route = args.isEmpty ? 'const $routeType()' : '$routeType($args)';
    final dispatched = 'GoAction.$method($route)';
    edits.add(
      insertIntoList(
        elements: created.arguments.arguments,
        closer: created.arguments.rightParenthesis,
        element: '$callback: ($lambda) => dispatch($dispatched)',
      ),
    );
    changes.add('dispatch($dispatched)');

    // `builder: (context, vm) => CatalogPage(onTapItem: vm.onTapItem)`. The
    // page gains an argument, so a `const` construction cannot stay const.
    final made = Construction.firstIn(
      unit,
      (made) => made.fullName == pageClass,
    );
    if (made != null && !page.existsSync()) {
      // The connector would hand the page a callback [wirePage] never gives
      // it a parameter for — a page imported through a barrel, say, whose
      // file frx cannot name. Half a hop, and a connector that no longer
      // compiles.
      throw FrxRefusal(
        '${p.relative(connector.path)} builds `$pageClass(...)` but its file '
        'is not where frx looks — the one the connector imports by name, or '
        '${p.relative(page.path)} — so the page could not gain the `$callback` '
        'the connector would pass. Import the page by its own file and run '
        'this again.',
      );
    }
    if (made != null) {
      final keyword = made.constKeyword;
      if (keyword != null) {
        edits.add(Edit.replace(keyword.offset, made.nameOffset, ''));
      }
      edits.add(
        insertIntoList(
          elements: made.arguments.arguments,
          closer: made.arguments.rightParenthesis,
          element: '$callback: vm.$callback',
        ),
      );
      changes.add('$pageClass($callback: vm.$callback)');
    } else if (page.existsSync()) {
      // The page is there and [wirePage] will give it a required callback,
      // which this connector would then never pass: half a hop, reported as
      // done, and a connector that no longer compiles. Refused whole instead.
      throw FrxRefusal(
        '${p.relative(connector.path)} builds no `$pageClass(...)` frx can '
        'find — a prefixed or torn-off construction, say — so the page would '
        'gain a required `$callback` that nothing passes. Construct it as '
        '`$pageClass(...)` in the builder and run this again.',
      );
    }

    // The imports after the structural edits, whose offsets an import above
    // them would move — one re-parse each, see [addImports].
    final added = addImports(applyEdits(content, edits), [
      '$navigation/app_router.dart',
      '$navigation/go_action.dart',
    ]);
    return Edited(
      source: added.source,
      changes: [...added.changes, ...changes],
    );
  }

  /// Wires the receiving end into the dumb page: the constructor parameter and
  /// the field. What the page *does* with the callback is left alone — which
  /// button calls it is the one part of this frx cannot know.
  Edited wirePage({
    required String callback,
    required String pageClass,
    required List<NavParam> params,
  }) {
    final (source: content, :unit) = sourceIndex.snapshotToEdit(page);
    final cls = classNamed(unit, pageClass);
    if (cls == null) {
      throw FrxRefusal('no `class $pageClass` in the page file');
    }

    if (declaresField(cls, callback)) {
      return Edited.nothing(content);
    }

    final ctor = _constructor(cls);
    if (ctor == null) {
      throw FrxRefusal('`$pageClass` has no constructor');
    }

    final signature = _signature(params);
    return Edited(
      source: applyEdits(content, _addField(cls, ctor, signature, callback)),
      changes: ['$pageClass.$callback ($signature)'],
    );
  }

  /// The callback's parameter names, one per route parameter: its own name,
  /// unless that would shadow what the callback's body calls.
  ///
  /// The body is `dispatch(GoAction.push(Route(...)))`, and a parameter named
  /// after a route's `dispatch:` made `dispatch(…)` a call on the int —
  /// reported as wired, and a connector that does not compile. Such a name
  /// gets `Arg` on the end; the route's own label keeps the name it has.
  static List<String> _argumentNames(List<NavParam> params, String routeType) {
    final taken = {'dispatch', 'GoAction', routeType};
    final names = <String>[];
    for (final param in params) {
      var name = param.name;
      for (var n = 1; taken.contains(name); n++) {
        name = '${param.name}Arg${n == 1 ? '' : n}';
      }
      taken.add(name);
      names.add(name);
    }
    return names;
  }

  /// The callback's type — `void Function(int, String)` for two parameters.
  static String _signature(List<NavParam> params) =>
      'void Function(${params.map((p) => p.type).join(', ')})';

  static FieldConstructor? _constructor(ClassDeclaration c) =>
      generativeConstructorsOf(c).firstOrNull;

  /// The edits that make [cls] take a required [name] of [type] through
  /// [ctor] — before `super.key`, which convention keeps last. A constructor in
  /// the class header declares the field where it takes it.
  static List<Edit> _addField(
    ClassDeclaration cls,
    FieldConstructor ctor,
    String type,
    String name,
  ) => [
    ...insertNamedParameter(
      ctor.parameters,
      ctor.inHeader ? 'required final $type $name' : 'required this.$name',
      before: parameterNamed(ctor.parameters, 'key'),
    ),
    if (!ctor.inHeader) appendMember(cls.body, '\nfinal $type $name;'),
  ];

  /// The `_Vm(...)` that `fromStore` returns.
  static Construction? _vmCreation(ClassDeclaration factory) {
    final fromStore = methodNamed(factory.body, 'fromStore');
    final made = fromStore == null
        ? null
        : Construction.of(resultOf(fromStore.body));
    return made != null && made.fullName == '_Vm' ? made : null;
  }
}
