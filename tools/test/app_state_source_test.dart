import 'package:test/test.dart';
import 'package:tools/src/redux/app_state_source.dart';

import 'support/parses.dart';
import 'support/temp_tree.dart';

const _appState = r'''
import 'package:async_redux/async_redux.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import 'connectivity/models/connectivity_state.dart';
import 'log_in/models/log_in_state.dart';

part 'app_state.freezed.dart';

@freezed
abstract class AppState with _$AppState {
  const factory AppState({
    required ConnectivityState connectivity,
    required LogInState logIn,
    required Wait wait,
  }) = _AppState;

  factory AppState.initial() => const AppState(
    connectivity: ConnectivityState(),
    logIn: LogInState(),
    wait: Wait.empty,
  );
}
''';

void main() {
  late AppStateSource source;

  setUp(
    () => source = AppStateSource(
      TempTree('frx_appstate_').put('app_state.dart', _appState),
    ),
  );

  test('readSubstates lists the composed fields in source order', () {
    final subs = source.readSubstates();
    expect(subs.map((s) => s.field), ['connectivity', 'logIn', 'wait']);
    expect(subs.map((s) => s.type), [
      'ConnectivityState',
      'LogInState',
      'Wait',
    ]);
  });

  test('wire adds import, factory field, and initial() entry before wait', () {
    final r = source.wireSubstate(
      field: 'profile',
      type: 'ProfileState',
      importPath: 'profile/models/profile_state.dart',
    );
    expect(r.unchanged, isFalse);
    expect(r.changes, hasLength(3));

    // Re-parse the produced source to confirm the field is now composed and
    // still sits before the framework `wait` field (which must stay last).
    source.file.writeAsStringSync(r.source);
    final fields = source.readSubstates().map((s) => s.field).toList();
    expect(fields, ['connectivity', 'logIn', 'profile', 'wait']);
    expect(r.source, contains("import 'profile/models/profile_state.dart';"));
    expect(r.source, contains('profile: ProfileState()'));
    expectParses(r.source);
  });

  test('wire onto a state with no `wait` still produces valid Dart', () {
    // Every fixture here includes `wait`, which is the only thing the two
    // insertions had to anchor before. Without it they used to splice at the
    // closing delimiter and fuse onto the neighbour —
    // `logInrequired ProfileState profile` — and no assertion in the suite
    // noticed, because each one only asked whether its own fragment was
    // present.
    source.file.writeAsStringSync(r'''
@freezed
abstract class AppState with _$AppState {
  const factory AppState({required LogInState logIn}) = _AppState;

  factory AppState.initial() => const AppState(logIn: LogInState());
}
''');
    final r = source.wireSubstate(
      field: 'profile',
      type: 'ProfileState',
      importPath: 'profile/models/profile_state.dart',
    );

    expectParses(r.source);
    source.file.writeAsStringSync(r.source);
    expect(source.readSubstates().map((s) => s.field), ['logIn', 'profile']);
  });

  test('wire onto an empty factory opens the named group', () {
    // Inserted straight into `()`, `required ProfileState profile` is a
    // positional parameter, which does not parse.
    source.file.writeAsStringSync(r'''
@freezed
abstract class AppState with _$AppState {
  const factory AppState() = _AppState;

  factory AppState.initial() => const AppState();
}
''');
    final r = source.wireSubstate(
      field: 'profile',
      type: 'ProfileState',
      importPath: 'profile/models/profile_state.dart',
    );
    expect(r.source, contains('AppState({required ProfileState profile})'));
    expectParses(r.source);
  });

  test('unwire of the last field takes the group with it', () {
    // `({})` does not parse.
    source.file.writeAsStringSync(r'''
@freezed
abstract class AppState with _$AppState {
  const factory AppState({required LogInState logIn}) = _AppState;

  factory AppState.initial() => const AppState(logIn: LogInState());
}
''');
    final r = source.unwireSubstate(field: 'logIn');
    expect(r.source, contains('const factory AppState() = _AppState;'));
    expectParses(r.source);
  });

  test('wire is idempotent for an already-composed field', () {
    final r = source.wireSubstate(
      field: 'logIn',
      type: 'LogInState',
      importPath: 'log_in/models/log_in_state.dart',
    );
    expect(r.unchanged, isTrue);
    expect(r.source, _appState);
  });

  test('unwire is the inverse of wire (field set returns to the original)', () {
    final wired = source.wireSubstate(
      field: 'profile',
      type: 'ProfileState',
      importPath: 'profile/models/profile_state.dart',
    );
    source.file.writeAsStringSync(wired.source);

    final unwired = source.unwireSubstate(
      field: 'profile',
      importPath: 'profile/models/profile_state.dart',
    );
    expect(unwired.found, isTrue);
    source.file.writeAsStringSync(unwired.source);

    expect(source.readSubstates().map((s) => s.field), [
      'connectivity',
      'logIn',
      'wait',
    ]);
    expect(unwired.source, isNot(contains('profile_state.dart')));
    expect(unwired.source, isNot(contains('ProfileState')));
  });

  test('unwire drops the model import however it is spelled', () {
    // Matched on text, a `package:business/…` spelling of the same file stayed
    // behind while the folder it names was deleted.
    final tree = TempTree('frx_appstate_')
      ..put('business/pubspec.yaml', 'name: business\n');
    final wired = AppStateSource(
      tree.put(
        'business/lib/redux/app_state.dart',
        _appState.replaceFirst(
          "import 'log_in/models/log_in_state.dart';",
          "import 'package:business/redux/log_in/models/log_in_state.dart';",
        ),
      ),
    );
    final r = wired.unwireSubstate(
      field: 'logIn',
      importPath: 'log_in/models/log_in_state.dart',
    );
    expect(r.source, isNot(contains('log_in_state.dart')));
    expect(r.source, contains('connectivity_state.dart'));
  });

  test('unwire reports not-found for an absent field', () {
    final r = source.unwireSubstate(field: 'nope');
    expect(r.found, isFalse);
    expect(r.source, _appState);
  });
}
