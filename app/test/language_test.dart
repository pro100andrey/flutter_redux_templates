import 'dart:async';

import 'package:app/navigation/app_router.dart';
import 'package:async_redux/async_redux.dart';
import 'package:business/redux/app_state.dart';
import 'package:business/redux/language/actions/set_language_action.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:localization/localization.dart';
import 'package:ui/pages/home_page.dart';

import 'support/pump_app.dart';

void main() {
  testWidgets('the pages change their words, the covered one too', (
    tester,
  ) async {
    final app = await pumpApp(tester);
    unawaited(app.router.push(const RegistrationRoute()));
    await app.settle();

    await app.dispatch(SetLanguageAction('uk'));
    expect(find.text('Назад до входу'), findsOneWidget);

    await app.router.maybePop();
    await app.settle();
    expect(find.text('Увійти'), findsNWidgets(2));
    expect(find.text('Log in'), findsNothing);
  });

  testWidgets('so does a widget nobody rebuilds', (tester) async {
    final app = await pumpApp(tester);
    await app.show(HomePage(onPressedLogOut: () {}));
    expect(find.byTooltip('Log out'), findsOneWidget);

    await app.dispatch(SetLanguageAction('uk'));

    expect(find.byTooltip('Вийти'), findsOneWidget);
  });

  testWidgets('so do the words a connector chose in fromStore', (tester) async {
    final app = await pumpApp(tester, token: 'a');
    await app.show(
      StoreConnector<AppState, _Vm>(
        vm: _Factory.new,
        builder: (context, vm) => Text(vm.label),
      ),
    );
    expect(find.text('Log out'), findsOneWidget);

    await app.dispatch(SetLanguageAction('uk'));
    expect(find.text('Вийти'), findsOneWidget);

    await app.dispatch(SetLanguageAction('en'));
    expect(find.text('Log out'), findsOneWidget);
  });
}

class _Factory extends VmFactory<AppState, StatelessWidget, _Vm> {
  @override
  _Vm fromStore() => _Vm(label: S.current.logOut);
}

class _Vm extends Vm {
  _Vm({required this.label}) : super(equals: [label]);

  final String label;
}
