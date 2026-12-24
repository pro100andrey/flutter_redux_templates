import 'dart:async';

import 'package:app/app.dart';
import 'package:app/language.dart';
import 'package:app/navigation/app_router.dart';
import 'package:async_redux/async_redux.dart';
import 'package:business/redux/app_state.dart';
import 'package:business/redux/session/models/session_state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// The app as `runEnv` puts it together, minus the window, the environment and
/// the persistor.
class PumpedApp {
  PumpedApp._(this._tester, this.store, this.router);

  final WidgetTester _tester;
  final Store<AppState> store;
  final AppRouter router;

  /// The names of the open routes, bottom first.
  List<String> get stack => [for (final data in router.stackData) data.name];

  /// Lets navigation and its animations finish.
  ///
  /// Not `pumpAndSettle`: a page with an endless spinner never settles.
  Future<void> settle() async {
    for (var i = 0; i < 10; i++) {
      await _tester.pump(const Duration(milliseconds: 200));
    }
  }

  /// Puts [widget] over the open page — one instance for good, so nothing above
  /// it can make it build again.
  Future<void> show(Widget widget) async {
    router.navigatorKey.currentState!.overlay!.insert(
      OverlayEntry(builder: (context) => widget),
    );
    await settle();
  }

  Future<void> dispatch(ReduxAction<AppState> action) async {
    store.dispatchSync(action);
    await settle();
  }
}

/// Starts the app, with a session when [token] is given, and at [link] when the
/// platform opened it with one.
Future<PumpedApp> pumpApp(
  WidgetTester tester, {
  String? token,
  String? link,
}) async {
  if (link != null) {
    tester.platformDispatcher.defaultRouteNameTestValue = link;
    addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
  }

  final store = Store<AppState>(
    initialState: AppState.initial().copyWith(
      session: SessionState(token: token),
    ),
  );
  final words = loadWordsAhead(store);
  // Not awaited: the test's clock has stopped by then, and it would never end.
  addTearDown(() => unawaited(words.cancel()));
  final app = PumpedApp._(tester, store, AppRouter(store));

  await tester.pumpWidget(
    StoreProvider<AppState>(
      store: store,
      child: AppConnector(routerConfig: app.router.sessionConfig()),
    ),
  );
  await app.settle();
  return app;
}
