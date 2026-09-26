import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/commands/target_resolver.dart';
import 'package:tools/src/model/artifact_kind.dart';
import 'package:tools/src/model/page_artifact.dart';
import 'package:tools/src/model/substate_artifact.dart';
import 'package:tools/src/redux/app_state_source.dart';
import 'package:tools/src/routing/routes_source.dart';
import 'package:tools/src/util/casing.dart';

import 'support/temp_tree.dart';

void main() {
  group('SubstateArtifact', () {
    final a = SubstateArtifact.parse('forgot password');

    test('derives the naming conventions from the name', () {
      expect(a.field, 'forgotPassword');
      expect(a.stateType, 'ForgotPasswordState');
      expect(a.selectorType, 'SelectForgotPassword');
      expect(a.actionClass, 'ForgotPasswordAction');
      expect(a.addActionClass, 'AddForgotPasswordAction');
      expect(a.retrieveActionClass, 'RetrieveForgotPasswordAction');
      expect(
        a.actionImportPath(a.retrieveActionStem.snake),
        'forgot_password/actions/retrieve_forgot_password_action.dart',
      );
      expect(a.folder, 'forgot_password');
      expect(
        a.stateImportPath,
        'forgot_password/models/forgot_password_state.dart',
      );
    });

    test('withSelectorType finds the substate that spells the type', () {
      expect(
        SubstateArtifact.withSelectorType(a.selectorType, [
          'log_in',
          'forgot_password',
        ])?.field,
        a.field,
      );
    });

    test('withSelectorType keeps the word breaks the type cannot carry', () {
      // Read back from the Pascal type, `SelectQAndA` was a slot `qandA`.
      expect(
        SubstateArtifact.withSelectorType('SelectQAndA', [
          '_scratch',
          'q_and_a',
        ])?.field,
        'qAndA',
      );
      expect(
        SubstateArtifact.withSelectorType('SelectQAndA', ['log_in']),
        isNull,
      );
    });

    test('withSelectorType declines what is not a selector type', () {
      // A type that merely starts with the prefix, and the bare prefix itself:
      // both would otherwise file rows under a substate that does not exist.
      for (final type in ['Select', 'LogInState', 'Selectors']) {
        expect(
          SubstateArtifact.withSelectorType(type, ['log_in', 'ors']),
          isNull,
          reason: type,
        );
      }
    });

    test('absolute file paths hang off the redux dir', () {
      final redux = Directory('/repo/business/lib/redux');
      expect(
        a.stateFile(redux).path,
        p.join(
          redux.path,
          'forgot_password',
          'models',
          'forgot_password_state.dart',
        ),
      );
      expect(a.dir(redux).path, p.join(redux.path, 'forgot_password'));
    });

    test('renamableBasenames maps only the generated basenames', () {
      final to = SubstateArtifact.parse('reset_password');
      expect(a.renamableBasenames(to), {
        'forgot_password_state.dart': 'reset_password_state.dart',
        'forgot_password_action.dart': 'reset_password_action.dart',
        'add_forgot_password_action.dart': 'add_reset_password_action.dart',
        'retrieve_forgot_password_action.dart':
            'retrieve_reset_password_action.dart',
      });
    });
  });

  group('PageArtifact', () {
    final a = PageArtifact.parse('log in');

    test('derives the naming conventions from the name', () {
      expect(a.routeType, 'LogInRoute');
      expect(a.pageClass, 'LogInPage');
      expect(a.connectorClass, 'LogInPageConnector');
      expect(a.connectorImport, '../connectors/log_in_page_connector.dart');
      expect(a.pageImport, 'package:ui/pages/log_in_page.dart');
      expect(a.defaultPath, '/log-in');
    });

    test('fromRouteType round-trips a <Pascal>Route', () {
      final p = PageArtifact.fromRouteType('LogInRoute');
      expect(p, isNotNull);
      expect(p!.routeType, 'LogInRoute');
      expect(p.name.snake, 'log_in');
    });

    test('fromRouteType returns null for a non-route type', () {
      expect(PageArtifact.fromRouteType('LogInPage'), isNull);
      expect(PageArtifact.fromRouteType('Anything'), isNull);
    });
  });

  group('TargetResolver.resolve', () {
    late TempTree tree;
    setUp(() => tree = TempTree('frx_resolver_'));

    AppStateSource appStateWith(String body) =>
        AppStateSource(tree.put('app_state.dart', body));

    RoutesSource routesWith(String body) =>
        RoutesSource(tree.put('app_router.dart', body));

    const appState = r'''
@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    required LogInState logIn,
    required Wait wait,
  }) = _AppState;
  factory AppState.initial() => const AppState(logIn: LogInState(), wait: Wait.empty);
}
''';

    const appRouter = '''
class AppRouter extends RootStackRouter {
  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: LogInRoute.page, path: '/log-in'),
  ];
}
''';

    test('both sources missing → not-in-project (70)', () {
      final r = const TargetResolver(
        null,
        null,
      ).resolve(Casing.parse('log_in'));
      expect(r.ok, isFalse);
      expect(r.code, 70);
    });

    test('a wired substate resolves to substate', () {
      final r = TargetResolver(
        appStateWith(appState),
        null,
      ).resolve(Casing.parse('log_in'));
      expect(r.ok, isTrue);
      expect(r.kind, ArtifactKind.substate);
    });

    test('a name matching neither → not wired (70)', () {
      final r = TargetResolver(
        appStateWith(appState),
        null,
      ).resolve(Casing.parse('nope'));
      expect(r.ok, isFalse);
      expect(r.code, 70);
    });

    test('a name matching both substate and page → ambiguous (64)', () {
      final r = TargetResolver(
        appStateWith(appState),
        routesWith(appRouter),
      ).resolve(Casing.parse('log_in'));
      expect(r.ok, isFalse);
      expect(r.code, 64);
    });

    test('--kind forces the kind without checking wiring', () {
      final r = TargetResolver(
        appStateWith(appState),
        null,
      ).resolve(Casing.parse('whatever'), forced: ArtifactKind.page);
      expect(r.ok, isTrue);
      expect(r.kind, ArtifactKind.page);
    });
  });
}
