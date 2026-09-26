import 'package:test/test.dart';
import 'package:tools/src/flow/flow_model.dart';
import 'package:tools/src/flow/route_map.dart';
import 'package:tools/src/graph/graph_model.dart';
import 'package:tools/src/graph/graph_reader.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/temp_tree.dart';

/// What a dispatch means, as each reader of it answers: the page walk (`frx
/// flow`), the route map built from it (`flow --routes`), and the graph.
///
/// The three are one question asked three ways, and every case here is a
/// shape where they once disagreed — or where one of them stopped reading.

const _redux = 'business/lib/redux';

const _appState = r'''
@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    required SessionState session,
    required LogInState logIn,
    required RegistrationState registration,
  }) = _AppState;
}
''';

/// A router registering `home` (initial) and `logIn`.
const _router = '''
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: HomeRoute.page, path: '/home', initial: true),
    AutoRoute(page: LogInRoute.page, path: '/login'),
  ];
}
''';

/// An action called [name] writing `<substate>.<field>`.
String _writing(String name, String substate, String field) =>
    '''
class $name extends Action {
  @override
  AppState reduce() => state.copyWith.$substate($field: null);
}
''';

/// The home page's connector, importing [imports] and exposing [fields] —
/// `name: expression` pairs — on its view-model.
String _home(List<String> imports, Map<String, String> fields) =>
    '''
${[for (final i in imports) "import '$i';"].join('\n')}

class _Factory extends VmFactory<AppState, HomePageConnector, _Vm> {
  @override
  _Vm fromStore() => _Vm(
${[for (final MapEntry(:key, :value) in fields.entries) '    $key: $value,'].join('\n')}
  );
}
''';

typedef _Read = ({AppGraph graph, RouteMap map, PageFlow home});

/// Writes [files] into a fresh workspace and reads it every way.
_Read _read(Map<String, String> files) {
  final tree = TempTree('frx_resolution_');
  for (final MapEntry(:key, :value) in {
    'app/lib/navigation/app_router.dart': _router,
    '$_redux/app_state.dart': _appState,
    ...files,
  }.entries) {
    tree.put(key, value);
  }
  final ws = FrxWorkspace.locate(startDir: tree.root.path);
  final map = RouteMapReader(ws).read();
  return (graph: GraphReader(ws).read(), map: map, home: map.flows['home']!);
}

Iterable<GraphEdge> _edges(AppGraph g, {String? from, String? to}) =>
    g.edges.where(
      (e) => (from == null || e.from == from) && (to == null || e.to == to),
    );

void main() {
  group('a folder or file under redux/ that is not an identifier', () {
    // `_shared/` and `2fa/` hold an `actions/` folder like any substate, and a
    // file of private steps has no class to be named by. Casing any of them
    // threw, and every flow read builds the action index — so one such
    // folder took `flow`, `flow --routes`, `flow --md` and the doctor's
    // docs check down with it.
    _Read read() => _read({
      '$_redux/session/actions/sign_out_action.dart': _writing(
        'SignOutAction',
        'session',
        'token',
      ),
      '$_redux/_shared/actions/noop_action.dart': _writing(
        'NoopAction',
        'session',
        'token',
      ),
      '$_redux/2fa/actions/verify_action.dart': _writing(
        'VerifyAction',
        'session',
        'token',
      ),
      '$_redux/session/actions/_steps.dart': '''
class _Step extends Action {
  @override
  AppState? reduce() => null;
}
''',
      // A file of private classes only, dispatching: named by its stem.
      'app/lib/widgets/_quiet_panel.dart': '''
import 'package:business/redux/session/actions/sign_out_action.dart';
class _Panel { void a() => dispatch(SignOutAction()); }
''',
      'app/lib/connectors/home_page_connector.dart': _home(
        [
          'package:business/redux/session/actions/sign_out_action.dart',
          'package:business/redux/_shared/actions/noop_action.dart',
        ],
        {
          'onSignOut': '() => dispatch(SignOutAction())',
          'onNoop': '() => dispatch(NoopAction())',
        },
      ),
    });

    test('is read past, and the rest is read', () {
      final r = read();
      expect(r.home.useCases.map((u) => u.name), ['onSignOut', 'onNoop']);
      expect(
        r.home.actions['SignOutAction']!.writesLabel,
        'session.token',
      );
      expect(
        _edges(
          r.graph,
          from: 'page:home',
          to: 'action:session.SignOutAction',
        ),
        isNotEmpty,
      );
    });

    test('a private-only action file is still indexed, by its stem', () {
      final r = read();
      expect(
        r.graph.nodes.where((n) => n.name == '_Step').map((n) => n.id),
        ['action:session._steps._Step'],
      );
    });
  });

  group('a package: import', () {
    /// Two same-named actions, so a dispatch the imports do not pin cannot
    /// be matched by name either: it resolves through the import or not at
    /// all.
    final twins = {
      '$_redux/log_in/actions/set_email_action.dart': _writing(
        'SetEmailAction',
        'logIn',
        'email',
      ),
      '$_redux/registration/actions/set_email_action.dart': _writing(
        'SetEmailAction',
        'registration',
        'email',
      ),
    };

    void expectResolved(_Read r) {
      expect(
        r.home.actions['SetEmailAction']!.writesLabel,
        'logIn.email',
      );
      final edge = _edges(
        r.graph,
        from: 'page:home',
        to: 'action:logIn.SetEmailAction',
      ).single;
      expect(edge.inferred, isFalse);
      expect(
        r.graph.orphans.map((o) => o.node.id),
        isNot(contains('action:logIn.SetEmailAction')),
      );
    }

    test('names the package its pubspec names, quoted or not', () {
      // YAML takes `name: "business"` as `business`; read with its quotes,
      // no `package:business/` import resolved and every action reached
      // only that way read as dispatched by nobody.
      expectResolved(
        _read({
          ...twins,
          'business/pubspec.yaml': 'name: "business"\n',
          'app/pubspec.yaml': "name: 'app' # the app\n",
          'app/lib/connectors/home_page_connector.dart': _home(
            ['package:business/redux/log_in/actions/set_email_action.dart'],
            {'onEmail': '(v) => dispatch(SetEmailAction())'},
          ),
        }),
      );
    });

    test('reaches a local package frx has no fixed name for', () {
      // A root-level `core/` package re-exporting the actions: its barrel
      // is followed like any other, once its `lib/` is known.
      expectResolved(
        _read({
          ...twins,
          'core/pubspec.yaml': 'name: acme_core\n',
          'core/lib/auth.dart': [
            "export 'package:business/redux/log_in/actions/",
            "set_email_action.dart';\n",
          ].join(),
          'app/lib/connectors/home_page_connector.dart': _home(
            ['package:acme_core/auth.dart'],
            {'onEmail': '(v) => dispatch(SetEmailAction())'},
          ),
        }),
      );
    });
  });
}
