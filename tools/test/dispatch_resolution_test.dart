import 'package:test/test.dart';
import 'package:tools/src/flow/flow_docs.dart';
import 'package:tools/src/flow/flow_model.dart';
import 'package:tools/src/flow/mermaid.dart';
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

/// `redux/` as the app imports it.
const _business = 'package:business/redux';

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

/// The home page's connector, importing [imports] — each a URI, optionally
/// followed by ` as prefix` — and exposing [fields], `name: expression`
/// pairs, on its view-model.
String _home(List<String> imports, Map<String, String> fields) =>
    '''
${[for (final i in imports) _import(i)].join('\n')}

class _Factory extends VmFactory<AppState, HomePageConnector, _Vm> {
  @override
  _Vm fromStore() => _Vm(
${[for (final MapEntry(:key, :value) in fields.entries) '    $key: $value,'].join('\n')}
  );
}
''';

String _import(String spec) => switch (spec.split(' as ')) {
  [final uri, final prefix] => "import '$uri' as $prefix;",
  _ => "import '$spec';",
};

typedef _Read = ({
  AppGraph graph,
  RouteMap map,
  PageFlow home,
  FlowDocs docs,
});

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
  return (
    graph: GraphReader(ws).read(),
    map: map,
    home: map.flows['home']!,
    docs: FlowDocs(ws),
  );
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

  group('two same-named actions imported under prefixes', () {
    // The prefix is what picks the import. Dropped, both dispatches went
    // through one map keyed by bare class name — the last import won — and
    // the log-in field was drawn writing the registration's email, as fact.
    _Read read() => _read({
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
      'app/lib/connectors/home_page_connector.dart': _home(
        [
          '$_business/log_in/actions/set_email_action.dart as login',
          '$_business/registration/actions/set_email_action.dart as reg',
        ],
        {
          'onLogIn': '(v) => dispatch(login.SetEmailAction())',
          'onRegister': '(v) => dispatch(reg.SetEmailAction())',
          'onReset': '() => dispatch(const reg.SetEmailAction())',
        },
      ),
    });

    test('each reaches the action its own prefix imports', () {
      final r = read();
      expect(
        r.home.actions['login.SetEmailAction']!.writesLabel,
        'logIn.email',
      );
      expect(
        r.home.actions['reg.SetEmailAction']!.writesLabel,
        'registration.email',
      );
      expect(
        [for (final u in r.home.useCases) u.steps.single.target],
        ['login.SetEmailAction', 'reg.SetEmailAction', 'reg.SetEmailAction'],
      );
    });

    test('and the graph agrees, without guessing', () {
      final r = read();
      for (final (via, substate) in [
        ('onLogIn', 'logIn'),
        ('onRegister', 'registration'),
        ('onReset', 'registration'),
      ]) {
        final edge = _edges(
          r.graph,
          from: 'page:home',
        ).where((e) => e.via == via).single;
        expect(edge.to, 'action:$substate.SetEmailAction', reason: via);
        expect(edge.inferred, isFalse, reason: via);
      }
    });
  });

  group('an action outside the substates, imported', () {
    // App-level actions are the ones that may dispatch a `GoAction` — the
    // `business` package cannot see the router. The page walk resolved a
    // dispatch through the action index alone, which lists
    // `redux/<substate>/actions/`, so such an action became a bare name:
    // no writes, no cascade, and the hop it makes gone from the map.
    const logOut = '''
class LogOutAction extends Action {
  @override
  AppState reduce() {
    dispatch(GoAction.replace(const LogInRoute()));
    return state.copyWith.session(token: null);
  }
}
''';

    _Read read({bool twin = false}) => _read({
      'app/lib/navigation/log_out_action.dart': logOut,
      // The same class name under a substate, which a match by name alone
      // would take for it.
      if (twin)
        '$_redux/session/actions/log_out_action.dart': _writing(
          'LogOutAction',
          'session',
          'locale',
        ),
      'app/lib/connectors/home_page_connector.dart': _home(
        ['../navigation/log_out_action.dart'],
        {'onLogOut': '() => dispatch(LogOutAction())'},
      ),
    });

    test('is read from the file the import names', () {
      for (final twin in [false, true]) {
        final action = read(twin: twin).home.actions['LogOutAction']!;
        expect(action.file, endsWith('log_out_action.dart'), reason: '$twin');
        expect(action.file, contains('navigation'), reason: '$twin');
        expect(action.writesLabel, 'session.token', reason: '$twin');
        expect(
          action.dispatches.map((d) => d.route),
          ['LogInRoute'],
          reason: '$twin',
        );
      }
    });

    test('and the hop it makes is on the map', () {
      for (final twin in [false, true]) {
        final r = read(twin: twin);
        final hop = r.map.edges.single;
        expect((hop.from, hop.to), ('home', 'logIn'), reason: '$twin');
        expect(hop.fromAction, isTrue, reason: '$twin');
        expect(hop.inferred, isFalse, reason: '$twin');
        expect(
          _edges(r.graph, from: 'page:home', to: 'page:logIn').single.inferred,
          isFalse,
          reason: '$twin',
        );
      }
    });

    test('is never taken for a same-named action the import did not name', () {
      final r = read(twin: true);
      expect(
        _edges(r.graph, to: 'action:session.LogOutAction'),
        isEmpty,
        reason: 'the import pinned another file',
      );
      final gap = r.graph.unresolved
          .where((u) => u.kind == UnresolvedKind.dispatchTarget)
          .single;
      expect(gap.expr, 'LogOutAction');
      expect(gap.why, contains('app/lib/navigation/log_out_action.dart'));
    });
  });

  group('an action matched by its name alone', () {
    // No import frx follows says which file it is; one substate declares a
    // class of that name, and that is taken — and said to be a guess, in the
    // flow and the map as it is in the graph.
    _Read read() => _read({
      '$_redux/session/actions/sign_out_action.dart': '''
class SignOutAction extends Action {
  @override
  AppState reduce() {
    dispatch(GoAction.replace(const LogInRoute()));
    return state.copyWith.session(token: null);
  }
}
''',
      'app/lib/connectors/home_page_connector.dart': _home(
        ['package:ghost/everything.dart'],
        {'onSignOut': '() => dispatch(SignOutAction())'},
      ),
    });

    test('is marked as matched by name, wherever it is drawn', () {
      final r = read();
      expect(r.home.inferred, {'SignOutAction'});
      expect(
        (r.home.toJson()['actions']! as Map)['SignOutAction'],
        containsPair('inferred', true),
      );
      expect(renderSequence(r.home), contains('matched by name'));
      final doc = r.docs.pageDocument(r.home);
      expect(doc, contains('| `SignOutAction` ≈ |'));
      expect(doc, contains('`≈` marks an action matched by its class name'));
      expect(r.map.edges.single.inferred, isTrue);
      expect(
        _edges(r.graph, from: 'page:home', to: 'page:logIn').single.inferred,
        isTrue,
      );
      expect(
        _edges(
          r.graph,
          from: 'page:home',
          to: 'action:session.SignOutAction',
        ).single.inferred,
        isTrue,
      );
    });

    test('and read through an import, is not', () {
      final r = _read({
        '$_redux/session/actions/sign_out_action.dart': _writing(
          'SignOutAction',
          'session',
          'token',
        ),
        'app/lib/connectors/home_page_connector.dart': _home(
          ['$_business/session/actions/sign_out_action.dart'],
          {'onSignOut': '() => dispatch(SignOutAction())'},
        ),
      });
      expect(r.home.inferred, isEmpty);
      expect(
        (r.home.toJson()['actions']! as Map)['SignOutAction'],
        isNot(contains('inferred')),
      );
      expect(renderSequence(r.home), isNot(contains('matched by name')));
      expect(r.docs.pageDocument(r.home), isNot(contains('≈')));
    });
  });

  group('two regions dispatching same-named actions', () {
    // Each region resolves through its own imports — the graph already
    // did. The page's actions were keyed by spelling across regions, so the
    // second region's `SetEmailAction` reused the first region's reading,
    // and the flow drew the sign-up field writing the log-in email.
    String region(String name, String substate) =>
        '''
import '$_business/$substate/actions/set_email_action.dart';

class ${name}Connector extends StatelessWidget {}

class _Factory extends VmFactory<AppState, ${name}Connector, _Vm> {
  @override
  _Vm fromStore() => _Vm(onEmail: (v) => dispatch(SetEmailAction()));
}
''';

    _Read read() => _read({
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
      'app/lib/connectors/login_region_connector.dart': region(
        'LoginRegion',
        'log_in',
      ),
      'app/lib/connectors/signup_region_connector.dart': region(
        'SignupRegion',
        'registration',
      ),
      // A third region reaching the second one's action: one entry for it.
      'app/lib/connectors/team_region_connector.dart': region(
        'TeamRegion',
        'registration',
      ),
      'app/lib/connectors/home_page_connector.dart': '''
import 'login_region_connector.dart';
import 'signup_region_connector.dart';
import 'team_region_connector.dart';

class HomePageConnector extends StatelessWidget {
  @override
  Widget build(BuildContext context) => HomePage(
    login: const LoginRegionConnector(),
    signup: const SignupRegionConnector(),
    team: const TeamRegionConnector(),
  );
}
''',
    });

    test('each region reads its own', () {
      final r = read();
      final writes = {
        for (final u in r.home.useCases)
          u.qualifiedLabel: r
              .home
              .actions[r.home.actionKeyOf(u, u.steps.single)]
              ?.writesLabel,
      };
      expect(writes, {
        'LoginRegion ▸ onEmail': 'logIn.email',
        'SignupRegion ▸ onEmail': 'registration.email',
        'TeamRegion ▸ onEmail': 'registration.email',
      });
      // And the graph, as before, agrees.
      for (final substate in ['logIn', 'registration']) {
        expect(
          _edges(
            r.graph,
            from: 'page:home',
            to: 'action:$substate.SetEmailAction',
          ),
          isNotEmpty,
          reason: substate,
        );
      }
    });

    test('and every rendering draws them apart', () {
      final r = read();
      final json = r.home.toJson();
      final actions = json['actions']! as Map<String, Object?>;
      expect(actions.keys, [
        'SetEmailAction',
        'SetEmailAction (SignupRegion)',
      ]);
      final steps = [
        for (final u in json['useCases']! as List<Object?>)
          ((u! as Map)['steps'] as List).single as Map,
      ];
      expect(steps.first.containsKey('action'), isFalse);
      expect(steps.skip(1).map((s) => s['action']), [
        'SetEmailAction (SignupRegion)',
        'SetEmailAction (SignupRegion)',
      ]);

      final diagram = renderSequence(r.home);
      expect(diagram, contains('copyWith(logIn.email)'));
      expect(diagram, contains('copyWith(registration.email)'));
      expect(
        r.docs.pageDocument(r.home),
        contains(
          '| `SignupRegion ▸ onEmail` | `SetEmailAction` | '
          '`registration.email` |',
        ),
      );
    });
  });

  group('a region built through an import prefix', () {
    test('is walked, and built', () {
      for (final build in [
        'panel.PanelConnector()',
        'panel.PanelConnector.dialog()',
        'const panel.PanelConnector()',
        'new PanelConnector.dialog()',
      ]) {
        final r = _read({
          '$_redux/session/actions/sign_out_action.dart': _writing(
            'SignOutAction',
            'session',
            'token',
          ),
          'app/lib/connectors/panel_connector.dart':
              '''
import '$_business/session/actions/sign_out_action.dart';

class PanelConnector extends StatelessWidget {
  const PanelConnector();
  const PanelConnector.dialog();
}

class _Factory extends VmFactory<AppState, PanelConnector, _Vm> {
  @override
  _Vm fromStore() => _Vm(onSignOut: () => dispatch(SignOutAction()));
}
''',
          'app/lib/connectors/home_page_connector.dart':
              '''
import 'panel_connector.dart' as panel;
import 'panel_connector.dart';

class HomePageConnector extends StatelessWidget {
  @override
  Widget build(BuildContext context) => HomePage(panel: $build);
}
''',
        });
        expect(r.home.regions, ['PanelConnector'], reason: build);
        expect(
          r.home.useCases.map((u) => u.qualifiedLabel),
          ['Panel ▸ onSignOut'],
          reason: build,
        );
        expect(
          _edges(
            r.graph,
            to: 'consumer:PanelConnector',
          ).where((e) => e.kind == EdgeKind.builds).map((e) => e.from),
          ['page:home'],
          reason: build,
        );
        expect(r.graph.orphans, isEmpty, reason: build);
      }
    });
  });

  group('a dot shorthand named like a member of the factory', () {
    test('is not followed into the member', () {
      // `.search` is a static member of the parameter's type — an enum
      // value, a constant — and not the factory's `search()`. Read as a bare
      // name, it was followed there, and `query` was drawn dispatching what
      // `search()` dispatches.
      final r = _read({
        '$_redux/session/actions/set_token_action.dart': _writing(
          'SetTokenAction',
          'session',
          'token',
        ),
        'app/lib/connectors/home_page_connector.dart':
            '''
import '$_business/session/actions/set_token_action.dart';

class _Factory extends VmFactory<AppState, HomePageConnector, _Vm> {
  void search() => dispatchSync(SetTokenAction());

  @override
  _Vm fromStore() => _Vm(
    query: FieldVm(inputAction: .search),
    mode: .search(),
  );
}
''',
      });
      expect(r.home.useCases, isEmpty);
      expect(
        _edges(r.graph, from: 'page:home').where((e) => e.via != null),
        isEmpty,
      );
    });
  });

  group('a named constructor written with `new`', () {
    test('constructs its class, not one called after the constructor', () {
      // Unresolved, `new SetTokenAction.clear()` has the shape of a prefixed
      // type, `new a.SetTokenAction()`: read that way, the class was `clear`.
      final r = _read({
        '$_redux/session/actions/set_token_action.dart': '''
class SetTokenAction extends Action {
  SetTokenAction.clear();
  @override
  AppState reduce() => state.copyWith.session(token: null);
}
''',
        'app/lib/connectors/home_page_connector.dart': _home(
          ['package:business/redux/session/actions/set_token_action.dart'],
          {'onClear': '() => dispatchSync(new SetTokenAction.clear())'},
        ),
      });
      final step = r.home.useCases.single.steps.single;
      expect(step.target, 'SetTokenAction.clear');
      expect(step.className, 'SetTokenAction');
      expect(step.constructor, 'clear');
      expect(
        _edges(
          r.graph,
          from: 'page:home',
          to: 'action:session.SetTokenAction',
        ),
        isNotEmpty,
      );
      expect(r.graph.node('action:clear'), isNull);
      expect(r.graph.orphans, isEmpty);
    });
  });
}
