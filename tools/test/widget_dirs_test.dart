import 'dart:io';

import 'package:test/test.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// The folder list behind `list-widget-dirs` and the extension's picker. It is
/// a suggestion, not the allowed set — `--dir` also takes a name that does not
/// exist yet — so what matters is that it only ever suggests real homes.
void main() {
  final fx = useFixture(format: false);

  void put(String relative) => fx.put(relative, '// x\n');

  List<String> dirs() => FrxWorkspace(fx.root).widgetDirs();

  test('a folder holding widgets is suggested', () {
    put('ui/lib/buttons/button.dart');
    put('ui/lib/tiles/demo_tile.dart');
    expect(dirs(), containsAll(['buttons', 'tiles']));
  });

  test('an empty folder is not — it is no established home', () {
    // The fixture ships `ui/lib/widgets/.keep`: the folder the old default
    // created and nobody filled.
    expect(dirs(), isNot(contains('widgets')));
  });

  test('a folder with no .dart file is not suggested', () {
    put('ui/lib/assets/logo.svg');
    expect(dirs(), isNot(contains('assets')));
  });

  test('pages are excluded — add-page owns them, and wires the route', () {
    put('ui/lib/pages/home_page.dart');
    expect(dirs(), isNot(contains('pages')));
  });

  test('the non-widget layers are excluded', () {
    put('ui/lib/theme/common.dart');
    put('ui/lib/models/value_changed.dart');
    put('ui/lib/generated/assets.gen.dart');
    expect(dirs(), isNot(anyElement(isIn(['theme', 'models', 'generated']))));
  });

  test('the list is sorted, so the picker order is stable', () {
    put('ui/lib/tiles/a.dart');
    put('ui/lib/alerts/a.dart');
    put('ui/lib/inputs/a.dart');
    final got = dirs();
    expect(got, orderedEquals([...got]..sort()));
  });

  test('a ui package with no lib yields nothing rather than throwing', () {
    Directory(fx.path('ui/lib')).deleteSync(recursive: true);
    expect(dirs(), isEmpty);
  });

  test(
    'a non-widget folder is refused as --dir, not just unsuggested',
    () async {
      // The exclusion list governs what is offered; without it also guarding
      // the command, `--dir theme` drops a widget into the theme layer.
      for (final dir in ['pages', 'theme', 'models']) {
        final res = await runInProcess(fx, [
          'add-widget',
          'card',
          '-k',
          'view',
          '--dir',
          dir,
        ]);
        expect(res.exitCode, 64, reason: 'expected --dir $dir to be refused');
        expect(res.stderr, contains('not a widget folder'));
      }
    },
  );

  test('an existing folder is targetable as it is named', () async {
    // widgetDirs lists basenames verbatim, so a folder that predates the
    // convention must still be usable — otherwise the picker offers a value
    // the command rejects.
    put('ui/lib/myWidgets/legacy.dart');
    expect(dirs(), contains('myWidgets'));
    final res = await runInProcess(fx, [
      'add-widget',
      'card',
      '-k',
      'view',
      '--dir',
      'myWidgets',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(fx.file('ui/lib/myWidgets/card.dart').existsSync(), isTrue);
  });

  test('a new folder still has to follow the convention', () async {
    final res = await runInProcess(fx, [
      'add-widget',
      'card',
      '-k',
      'view',
      '--dir',
      'myCards',
    ]);
    expect(res.exitCode, 64);
    expect(res.stderr, contains('my_cards'));
  });
}
