import 'dart:async';

import 'package:app/navigation/app_router.dart';
import 'package:business/redux/session/actions/set_token_action.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ui/pages/home_page.dart';
import 'package:ui/pages/log_in_page.dart';
import 'package:ui/pages/registration_page.dart';

import 'support/pump_app.dart';

/// Nothing in the app navigates on a log-in or a log-out: the token changes and
/// the auth guard is trusted to move the user. This is what holds it to that.
void main() {
  const inside = [HomeRoute.name];
  const outside = [LogInRoute.name];

  testWidgets('without a session the app opens on the log-in page', (
    tester,
  ) async {
    final app = await pumpApp(tester);

    expect(find.byType(LogInPage), findsOneWidget);
    expect(app.stack, outside);
  });

  testWidgets('with a session it opens on the home page', (tester) async {
    final app = await pumpApp(tester, token: 'a');

    expect(find.byType(HomePage), findsOneWidget);
    expect(app.stack, inside);
  });

  testWidgets('every log-in and log-out changes the page', (tester) async {
    final app = await pumpApp(tester);

    for (final token in ['a', 'b']) {
      await app.dispatch(SetTokenAction(value: token));
      expect(find.byType(HomePage), findsOneWidget);
      expect(app.stack, inside);

      await app.dispatch(SetTokenAction(value: null));
      expect(find.byType(LogInPage), findsOneWidget);
      expect(app.stack, outside);
    }
  });

  testWidgets('a log-in leaves no page of the auth area behind', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    unawaited(app.router.push(const RegistrationRoute()));
    await app.settle();
    expect(find.byType(RegistrationPage), findsOneWidget);

    await app.dispatch(SetTokenAction(value: 'a'));

    expect(find.byType(HomePage), findsOneWidget);
    expect(app.stack, inside);
  });

  testWidgets('a session that ends as it starts leaves one page', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    app.store.dispatchSync(SetTokenAction(value: 'a'));
    await app.dispatch(SetTokenAction(value: null));
    expect(app.stack, outside);

    await app.dispatch(SetTokenAction(value: 'b'));
    expect(app.stack, inside);
  });

  testWidgets('a page of the other side is refused', (tester) async {
    final app = await pumpApp(tester);
    unawaited(app.router.push(const HomeRoute()));
    await app.settle();
    expect(app.stack, outside);

    await app.dispatch(SetTokenAction(value: 'a'));
    unawaited(app.router.push(const LogInRoute()));
    await app.settle();
    expect(app.stack, inside);
  });

  testWidgets('a link is held to the session too', (tester) async {
    final app = await pumpApp(tester, link: '/home');
    expect(app.stack, outside);

    await app.dispatch(SetTokenAction(value: 'a'));
    expect(app.stack, inside);
  });

  // The first change of any kind is news to the listener, whatever it was.
  testWidgets('typing moves nobody', (tester) async {
    final app = await pumpApp(tester);
    unawaited(app.router.push(const RegistrationRoute()));
    await app.settle();
    final field = find.byType(EditableText).first;
    final before = tester.state<EditableTextState>(field);

    await tester.enterText(field, 'a@b.c');
    await app.settle();

    expect(app.stack, [LogInRoute.name, RegistrationRoute.name]);
    expect(tester.state<EditableTextState>(field), same(before));
    expect(before.widget.focusNode.hasFocus, isTrue);
  });
}
