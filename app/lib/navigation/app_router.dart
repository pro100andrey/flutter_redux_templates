import 'dart:async';

import 'package:async_redux/async_redux.dart';
import 'package:auto_route/auto_route.dart';
import 'package:business/redux/app_state.dart';
import 'package:flutter/widgets.dart';

import '../connectors/forgot_password_page_connector.dart';
import '../connectors/home_page_connector.dart';
import '../connectors/log_in_page_connector.dart';
import '../connectors/registration_page_connector.dart';
import '../connectors/reset_password_page_connector.dart';
import '../connectors/splash_page_connector.dart';

part 'app_router.gr.dart';

/// The single app router instance. Assigned once by [createAppRouter].
/// Navigation goes through it — directly, or (preferred) via `GoAction`.
late final AppRouter appRouter;

/// Builds the one and only [AppRouter] and stores it in [appRouter]. The store
/// is injected so the auth guard can read the session synchronously.
AppRouter createAppRouter(Store<AppState> store) =>
    appRouter = AppRouter(store);

/// The app router. Route classes (`LogInRoute`, `HomeRoute`, …) are generated
/// into `app_router.gr.dart` from the `@RoutePage()` connectors, so adding a
/// page is: annotate a connector, add one `AutoRoute` line here, run
/// build_runner. The auth gate lives in [_AuthGuard], re-run whenever the
/// logged-in state flips (see [sessionConfig]).
@AutoRouterConfig(replaceInRouteName: 'PageConnector|Page,Route')
class AppRouter extends RootStackRouter {
  AppRouter(this._store);

  final Store<AppState> _store;

  /// What `MaterialApp.router` is given: [config], with the auth guard re-run
  /// whenever a session appears or ends — the auto_route analogue of
  /// go_router's `refreshListenable`.
  RouterConfig<UrlState> sessionConfig() => config(
    reevaluateListenable: ReevaluateListenable.stream(
      // The same selector the guard decides on, so the two cannot drift.
      _store.onChange
          .map((state) => SelectSession(state).isAvailable)
          .distinct(),
    ),
  );

  @override
  List<AutoRouteGuard> get guards => [_AuthGuard(_store)];

  @override
  List<AutoRoute> get routes => [
    AutoRoute(page: SplashRoute.page, path: '/splash', initial: true),
    AutoRoute(page: LogInRoute.page, path: '/login'),
    AutoRoute(page: RegistrationRoute.page, path: '/registration'),
    AutoRoute(page: ForgotPasswordRoute.page, path: '/forgot-password'),
    AutoRoute(page: ResetPasswordRoute.page, path: '/reset-password'),
    AutoRoute(page: HomeRoute.page, path: '/home'),
  ];
}

/// Auth gate as a global guard — the auto_route analogue of the old go_router
/// `redirect`. Reads the session straight from the store; combined with a
/// `reevaluateListenable` on the session token, it re-runs whenever login
/// state flips, so logging in/out bounces the user to the right area.
class _AuthGuard extends AutoRouteGuard with Selectors {
  const _AuthGuard(this._store);

  final Store<AppState> _store;

  /// The one member the facade asks for — read live, so every run of the
  /// guard sees the store as it is at that moment, not as it was when the
  /// guard was built.
  @override
  AppState get state => _store.state;

  /// Routes reachable while logged out. Everything else requires a session.
  static const Set<String> _authArea = {
    LogInRoute.name,
    RegistrationRoute.name,
    ForgotPasswordRoute.name,
    ResetPasswordRoute.name,
  };

  @override
  void onNavigation(NavigationResolver resolver, StackRouter router) {
    // Through the selector, not `_store.state.session.token != null`: the
    // facade is where "is there a session" is spelled, and spelling it again
    // here left `SelectSession.isAvailable` with no reader at all.
    final loggedIn = session.isAvailable;
    final name = resolver.routeName;

    // Splash is a pure gate: nobody stays on it.
    if (name != SplashRoute.name && _authArea.contains(name) != loggedIn) {
      resolver.next();
      return;
    }

    // Answered with a refusal and a new stack, not with `redirectUntil`: that
    // one keeps the refused route waiting for an answer, the re-run after a
    // log-in then waits for it too, and the user stays where they were.
    resolver.next(false);
    unawaited(
      router.root.replaceAll([
        if (loggedIn) const HomeRoute() else const LogInRoute(),
      ]),
    );
  }
}
