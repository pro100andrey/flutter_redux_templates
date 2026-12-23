import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// A reader that already holds a workspace must stay inside it.
///
/// `FrxWorkspace` keys on `app/lib/navigation/app_router.dart` and
/// `AppStateSource.locate` keys on `business/lib/redux/app_state.dart`, so a
/// project with a router and no `AppState` is exactly where the second walk
/// answers differently — by climbing *out*. Measured before this was closed:
/// `frx doctor` run inside such a project reported an orphan belonging to the
/// repository above it, and `--fix` deleted it.
void main() {
  final outer = useFixture();
  late Directory inner;

  setUp(() {
    // An orphan in the outer repo: a substate folder with a state file, never
    // composed into its `AppState`. This is what `--fix` used to reach for.
    outer.put(
      'business/lib/redux/ghost/models/ghost_state.dart',
      'class GhostState {}\n',
    );

    // An inner project: a router, and no business tree at all.
    inner = Directory(outer.path('example'));
    outer.put(
      'example/app/lib/navigation/app_router.dart',
      outer.read('app/lib/navigation/app_router.dart'),
    );
  });

  Future<List<Map<String, Object?>>> findings() async {
    final r = await runInProcess(outer, [
      'doctor',
      '--json',
      '--root',
      inner.path,
    ]);
    return ((jsonDecode(r.stdout) as Map)['findings'] as List)
        .cast<Map<String, Object?>>();
  }

  test('the audit reports nothing about the repository above it', () async {
    final messages = [for (final f in await findings()) '${f['message']}'];
    expect(
      messages.where((m) => m.contains('ghost')),
      isEmpty,
      reason: 'it reported an orphan that lives outside the root it printed',
    );
    expect(
      messages,
      contains(contains('AppState not found')),
      reason: 'the absence itself is what it should say',
    );
  });

  test('--fix deletes nothing outside the root it was given', () async {
    await runInProcess(outer, ['doctor', '--fix', '--root', inner.path]);
    expect(
      Directory(
        p.join(outer.root.path, 'business/lib/redux/ghost'),
      ).existsSync(),
      isTrue,
      reason: 'a repair reached out of the project it was pointed at',
    );
  });

  test('the graph refuses rather than modelling the tree above', () async {
    final r = await runInProcess(outer, [
      'graph',
      '--json',
      '--root',
      inner.path,
    ]);
    expect(r.exitCode, 70);
    expect(r.stderr, contains('no AppState'));
    expect(r.stdout, isNot(contains('ghost')));
  });

  test('remove acts on nothing outside the root it was given', () async {
    // `remove` resolved the workspace from `--root` and then walked up again
    // for `app_state.dart`: it deleted the outer `log_in/` and edited the
    // outer `AppState`, and exited 0.
    final appState = outer.read('business/lib/redux/app_state.dart');
    final r = await runInProcess(outer, [
      'remove',
      'log_in',
      '--kind',
      'substate',
      '--apply',
      '--no-format',
      '--root',
      inner.path,
    ]);
    expect(r.exitCode, 70, reason: r.stdout);
    expect(r.stderr, contains('app_state.dart'));
    expect(outer.read('business/lib/redux/app_state.dart'), appState);
    expect(
      Directory(outer.path('business/lib/redux/log_in')).existsSync(),
      isTrue,
    );
  });

  test('rename acts on nothing outside the root it was given', () async {
    // The same second walk, and with it gone a forced `--kind substate` in a
    // project with no `AppState` dereferenced the missing source: a null
    // check, a stack trace and exit 255 where `remove` refused.
    final appState = outer.read('business/lib/redux/app_state.dart');
    final r = await runInProcess(outer, [
      'rename',
      'log_in',
      'session',
      '--kind',
      'substate',
      '--apply',
      '--no-format',
      '--root',
      inner.path,
    ]);
    expect(r.exitCode, 70, reason: r.stdout);
    expect(r.stderr, contains('Could not locate app_state.dart'));
    expect(outer.read('business/lib/redux/app_state.dart'), appState);
  });
}
