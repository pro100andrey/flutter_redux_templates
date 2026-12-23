import 'dart:io';

import 'package:test/test.dart';
import 'package:tools/src/ast/ast_edit.dart';
import 'package:tools/src/routing/nav_source.dart';
import 'package:tools/src/util/refusal.dart';

import 'support/parses.dart';
import 'support/temp_tree.dart';

/// A connector exactly as `frx add-page` writes one — the shape every hop
/// starts from, and the one the wiring has to handle without help.
const _connector = '''
import 'package:async_redux/async_redux.dart';
import 'package:auto_route/auto_route.dart';
import 'package:business/redux/app_state.dart';
import 'package:flutter/material.dart';
import 'package:ui/pages/catalog_page.dart';

@RoutePage()
class CatalogPageConnector extends StatelessWidget {
  const CatalogPageConnector({super.key});

  @override
  Widget build(BuildContext context) => StoreConnector<AppState, _Vm>(
    debug: this,
    vm: () => _Factory(this),
    builder: (context, vm) => const CatalogPage(),
  );
}

class _Factory extends VmFactory<AppState, CatalogPageConnector, _Vm> {
  _Factory(super._connector);

  @override
  _Vm fromStore() => _Vm();
}

class _Vm extends Vm {
  _Vm() : super(equals: const []);
}
''';

const _page = '''
import 'package:flutter/material.dart';

class CatalogPage extends StatelessWidget {
  const CatalogPage({super.key});

  @override
  Widget build(BuildContext context) => const Placeholder();
}
''';

/// A destination connector with two typed route parameters.
const _itemConnector = '''
@RoutePage()
class ItemPageConnector extends StatelessWidget {
  const ItemPageConnector({required this.id, required this.slug, super.key});

  final int id;
  final String slug;
}
''';

File _tmp(String name, String content) =>
    TempTree('frx_nav_').put(name, content);

/// A hop from `CatalogPage`, over [connector] and [page] written to disk —
/// the editor reads both through the index, as the command has it do.
NavSource _nav({String connector = _connector, String page = _page}) =>
    NavSource(
      connector: _tmp('catalog_page_connector.dart', connector),
      page: _tmp('catalog_page.dart', page),
    );

void main() {
  group('reading the destination', () {
    test('takes each route parameter with its declared type', () {
      final params = NavSource.paramsOf(
        _tmp('item_page_connector.dart', _itemConnector),
      );
      // The path says `:id` exists; only the field says it is an int.
      expect(params.map((p) => '${p.type} ${p.name}'), [
        'int id',
        'String slug',
      ]);
    });

    test('and one declared in the class header the same way', () {
      final params = NavSource.paramsOf(
        _tmp('item_page_connector.dart', '''
class const ItemPageConnector({
  required final int id,
  required final String slug,
  super.key,
}) extends StatelessWidget {}
'''),
      );
      expect(params.map((p) => '${p.type} ${p.name}'), [
        'int id',
        'String slug',
      ]);
    });

    test('a destination with no parameters yields none', () {
      final params = NavSource.paramsOf(
        _tmp('home_page_connector.dart', '''
class HomePageConnector extends StatelessWidget {
  const HomePageConnector({super.key});
}
'''),
      );
      expect(params, isEmpty);
    });

    test('a field the constructor does not bind is not a route parameter', () {
      final params = NavSource.paramsOf(
        _tmp('item_page_connector.dart', '''
class ItemPageConnector extends StatelessWidget {
  const ItemPageConnector({required this.id, super.key});

  final int id;
  final ScrollController controller = ScrollController();
}
'''),
      );
      // A connector's own field would otherwise be handed to a route
      // constructor that does not accept it.
      expect(params.map((p) => p.name), ['id']);
    });
  });

  group('wiring the connector', () {
    Edited wire({
      List<NavParam> params = const [NavParam('id', 'int')],
      String connector = _connector,
    }) => _nav(connector: connector).wireConnector(
      callback: 'onTapItem',
      routeType: 'ItemRoute',
      method: 'push',
      params: params,
      pageClass: 'CatalogPage',
    );

    test('the result parses', () {
      expectParses(wire().source, reason: 'the wired connector');
    });

    test('opens a named group on a constructor that has none', () {
      // `_Vm()` takes nothing, and every generated one starts that way.
      // Inserting straight into its parameter list makes the callback
      // positional — `_Vm(required this.onTapItem)`, which does not parse.
      expect(wire().source, contains('_Vm({required this.onTapItem})'));
    });

    test('the callback dispatches the route with its arguments', () {
      expect(
        wire().source,
        contains(
          'onTapItem: (id) => dispatch(GoAction.push(ItemRoute(id: id)))',
        ),
      );
    });

    test('a page gaining an argument stops being const', () {
      final source = wire().source;
      // `const CatalogPage()` cannot take `vm.onTapItem`. The trailing comma
      // is `insertIntoList` filling an empty argument list; these editors
      // return source, and the command runs `dart format` over it.
      expect(source, contains('CatalogPage(onTapItem: vm.onTapItem,)'));
      expect(source, isNot(contains('const CatalogPage(')));
    });

    test('both imports land sorted, in one block', () {
      final source = wire().source;
      final router = source.indexOf("import '../navigation/app_router.dart';");
      final go = source.indexOf("import '../navigation/go_action.dart';");
      expect(router, greaterThan(0));
      expect(go, greaterThan(router), reason: 'sorted');
      // Computed against the same parse, the second aims at the spot the first
      // is about to take — and they land split by a blank line, out of order.
      expect(
        source.substring(router, go),
        isNot(contains('\n\n')),
        reason: 'one block, no blank line between them',
      );
    });

    test('a destination with no parameters takes no lambda argument', () {
      final source = wire(params: const []).source;
      expect(source, contains('onTapItem: () => dispatch('));
      expect(source, contains('final void Function() onTapItem;'));
    });

    test('two parameters arrive in order', () {
      final source = wire(
        params: const [NavParam('id', 'int'), NavParam('slug', 'String')],
      ).source;
      expect(source, contains('(id, slug) =>'));
      expect(source, contains('ItemRoute(id: id, slug: slug)'));
      expect(source, contains('final void Function(int, String) onTapItem;'));
    });

    test('a parameter that would shadow `dispatch` is renamed', () {
      // `(dispatch) => dispatch(…)` calls the parameter.
      final source = wire(params: const [NavParam('dispatch', 'int')]).source;
      expect(
        source,
        contains(
          'onTapItem: (dispatchArg) => '
          'dispatch(GoAction.push(ItemRoute(dispatch: dispatchArg)))',
        ),
      );
      expectParses(source);
    });

    test('a `_Vm` with a header declares the callback there, once', () {
      final connector = _connector.replaceFirst(
        'class _Vm extends Vm {\n  _Vm() : super(equals: const []);\n}',
        'class _Vm({required final int total}) extends Vm {\n'
            '  this : super(equals: [total]);\n}',
      );
      final wired = wire(connector: connector);
      expectParses(wired.source);
      expect(
        wired.source,
        contains(
          RegExp(
            r'class _Vm\(\{\s*required final int total,\s*'
            r'required final void Function\(int\) onTapItem,?\s*\}\)',
          ),
        ),
      );
      expect('onTapItem;'.allMatches(wired.source), isEmpty);
      expect(wire(connector: wired.source).changes, isEmpty);
    });

    test('wiring the same hop twice changes nothing', () {
      final once = wire().source;
      final twice = wire(connector: once);
      expect(twice.unchanged, isTrue);
      expect(twice.source, once);
    });

    test('--kind picks the GoAction factory', () {
      final source = _nav()
          .wireConnector(
            callback: 'onTapItem',
            routeType: 'ItemRoute',
            method: 'replace',
            params: const [],
            pageClass: 'CatalogPage',
          )
          .source;
      // `const`, because the route takes nothing: `pro_lints` has
      // `prefer_const_constructors` on, so the un-const form was scaffolded
      // code this repository's own analyzer refuses.
      expect(source, contains('GoAction.replace(const ItemRoute())'));
    });

    test('a connector frx did not write is refused, not mangled', () {
      expect(
        () => wire(connector: 'class Whatever {}'),
        throwsA(isA<FrxRefusal>()),
      );
    });

    test(
      'a page built in a form it cannot find is refused, not half-wired',
      () {
        // A prefixed construction is not `CatalogPage(...)` by name, so the
        // argument was skipped while the page still gained a required callback
        // — and the connector stopped compiling, with the command reporting
        // success.
        final prefixed = _connector
            .replaceFirst(
              "import 'package:ui/pages/catalog_page.dart';",
              "import 'package:ui/pages/catalog_page.dart' as ui;",
            )
            .replaceFirst('const CatalogPage()', 'const ui.CatalogPage()');
        expect(
          () => wire(connector: prefixed),
          throwsA(
            isA<FrxRefusal>().having(
              (r) => r.message,
              'message',
              allOf(
                contains('catalog_page_connector.dart'),
                contains('CatalogPage('),
              ),
            ),
          ),
        );
      },
    );

    test('a page it builds but whose file is not there is refused', () {
      // The connector would pass `onTapItem: vm.onTapItem` to a page that
      // never gains the parameter — wirePage has no file to edit.
      expect(
        () =>
            NavSource(
              connector: _tmp('catalog_page_connector.dart', _connector),
              page: TempTree('frx_nav_').file('catalog_page.dart'),
            ).wireConnector(
              callback: 'onTapItem',
              routeType: 'ItemRoute',
              method: 'push',
              params: const [],
              pageClass: 'CatalogPage',
            ),
        throwsA(
          isA<FrxRefusal>().having(
            (r) => r.message,
            'message',
            contains('builds `CatalogPage(...)`'),
          ),
        ),
      );
    });

    test('with no page file there is nothing to half-wire', () {
      // The command skips the page when it is not there, so the connector
      // needs no argument for it either.
      final wired =
          NavSource(
            connector: _tmp('catalog_page_connector.dart', _connector),
            page: TempTree('frx_nav_').file('catalog_page.dart'),
          ).wireConnector(
            callback: 'onTapItem',
            routeType: 'ItemRoute',
            method: 'push',
            params: const [],
            pageClass: 'OtherPage',
          );
      expect(wired.source, contains('final void Function() onTapItem;'));
    });

    test('a connector that does not parse is refused, naming it', () {
      // Offsets read off a recovered tree describe some other file.
      expect(
        () => wire(connector: _connector.replaceFirst('_Vm();', '_Vm(;')),
        throwsA(
          isA<FrxRefusal>().having(
            (r) => r.message,
            'message',
            contains('catalog_page_connector.dart does not parse'),
          ),
        ),
      );
    });
  });

  group('wiring the page', () {
    Edited wire({String page = _page}) => _nav(page: page).wirePage(
      callback: 'onTapItem',
      pageClass: 'CatalogPage',
      params: const [NavParam('id', 'int')],
    );

    test('the result parses', () {
      expectParses(wire().source, reason: 'the wired page');
    });

    test('the parameter goes before super.key, which stays last', () {
      expect(
        wire().source,
        contains('const CatalogPage({required this.onTapItem, super.key})'),
      );
    });

    test('an optional-positional constructor is refused, not mangled', () {
      // Dart forbids `[optional]` alongside named parameters, so there is no
      // place to put the callback — splicing it after the last parameter
      // lands it inside the brackets and the file stops parsing.
      expect(
        () => _nav(
          page:
              'class P extends StatelessWidget {\n'
              '  const P([this.a]);\n  final int? a;\n}\n',
        ).wirePage(callback: 'onTap', pageClass: 'P', params: const []),
        throwsA(isA<FrxRefusal>()),
      );
    });

    test('the field comes with it', () {
      expect(wire().source, contains('final void Function(int) onTapItem;'));
    });

    test('doing it twice changes nothing', () {
      final once = wire().source;
      final twice = wire(page: once);
      expect(twice.unchanged, isTrue);
      expect(twice.source, once);
    });
  });
}
