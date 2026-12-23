import 'dart:async';

import 'package:async_redux/async_redux.dart';
import 'package:auto_route/auto_route.dart';
import 'package:business/dependencies.dart';
import 'package:business/environment.dart';
import 'package:business/redux/app_state.dart';
import 'package:business/redux/store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pro_pretty_logging/pro_pretty_logging.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'errors.dart';
import 'navigation/app_router.dart';

bool get isDesktop =>
    [
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    ].contains(defaultTargetPlatform) &&
    !kIsWeb;

/// Sizes the desktop window and centres it, before the runner shows it on the
/// first frame.
///
/// Windows answers `getCurrent` with the active window alone, and a hidden one
/// is not active, so there it is asked again once that frame is up.
void _placeWindow() {
  if (!_tryPlaceWindow()) {
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then(
        (_) => _tryPlaceWindow(),
      ),
    );
  }
}

bool _tryPlaceWindow() {
  final window = WindowManager.instance.getCurrent();
  if (window == null) {
    return false;
  }

  window
    ..setSize(const Size(800, 640).toNative(), false)
    ..minimumSize = const Size(320, 640).toNative()
    ..center()
    ..show()
    ..focus();
  return true;
}

Future<void> runEnv(Environment env) async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.white,
      statusBarBrightness: Brightness.dark,
    ),
  );

  prettyLogging(enable: kDebugMode);

  final store = await createStore(env, onError: translateError);

  await (store.dependencies! as AppDependencies).warmUp();

  // Flushes the throttled persistor when the app is hidden, so a change made
  // in the last second before it was killed is not lost.
  persistAcrossLifecycle(store);

  final appRouter = createAppRouter(store);

  // ExceptionDialog sits above the router's Navigator (in the MaterialApp
  // builder), so its dialogs need a context *inside* the Navigator. Hand
  // async_redux the router's navigator key so it can find one.
  NavigateAction.setNavigatorKey(appRouter.navigatorKey);

  // Re-run the auth guard whenever the logged-in state flips, so login/logout
  // bounces the user to the right area — the auto_route analogue of
  // go_router's `refreshListenable`.
  final routerConfig = appRouter.config(
    reevaluateListenable: ReevaluateListenable.stream(
      // The same selector the guard decides on, so the two cannot drift.
      store.onChange
          .map((state) => SelectSession(state).isAvailable)
          .distinct(),
    ),
  );

  if (isDesktop) {
    _placeWindow();
  }

  runApp(
    StoreProvider(
      store: store,
      child: AppConnector(routerConfig: routerConfig),
    ),
  );
}
