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

  group('a folder inside a folder', () {
    Future<Ran> add(String dir, {String kind = 'view'}) => runInProcess(fx, [
      'add-widget',
      'pin',
      '-k',
      kind,
      '--dir',
      dir,
    ]);

    test('is listed by its path, and what holds no widgets is not', () {
      put('ui/lib/reader/composites/band.dart');
      put('ui/lib/reader/models/tone.dart');
      put('ui/lib/reader/.cache/x.dart');
      // `reader` itself holds folders and no file, so it is no home yet.
      expect(dirs(), ['reader/composites']);
    });

    test('is created, and the widget imports from where it is', () async {
      final res = await add('reader/composites', kind: 'field');
      expect(res.exitCode, 0, reason: res.stderr);
      final source = fx.read('ui/lib/reader/composites/pin_form_field.dart');
      expect(source, contains("import '../../models/value_changed.dart';"));
      expect(source, contains("import '../../inputs/input_form_field.dart';"));
    });

    test('inside the folder a part lives in, the import is one up', () async {
      final res = await add('inputs/codes', kind: 'field');
      expect(res.exitCode, 0, reason: res.stderr);
      expect(
        fx.read('ui/lib/inputs/codes/pin_form_field.dart'),
        contains("import '../input_form_field.dart';"),
      );
    });

    test('a path copied with `ui/lib/` in front is the same folder', () async {
      // It used to be refused for its slashes; taken as written now, it would
      // make ui/lib/ui/lib/.
      final res = await add('ui/lib/reader/composites/');
      expect(res.exitCode, 0, reason: res.stderr);
      expect(fx.file('ui/lib/reader/composites/pin.dart').existsSync(), isTrue);
    });

    test('what exists is taken as named, what is new is not', () async {
      put('ui/lib/myWidgets/legacy.dart');
      expect((await add('myWidgets/tiles')).exitCode, 0);
      final res = await add('myWidgets/newTiles');
      expect(res.exitCode, 64);
      expect(res.stderr, contains('"myWidgets/new_tiles"'));
    });

    test('a path out of ui/lib, or into what holds no widgets, is '
        'refused', () async {
      for (final dir in ['../../etc', '/etc', '..', '.', 'a/../../b']) {
        final res = await add(dir);
        expect(res.exitCode, 64, reason: dir);
        expect(res.stderr, contains('Invalid --dir'), reason: dir);
      }
      final models = await add('reader/models');
      expect(models.exitCode, 64);
      expect(models.stderr, contains('not a widget folder'));
    });

    test('its widgets are found by add-connector and remove', () async {
      expect((await add('reader/composites')).exitCode, 0);
      for (final name in ['Pin', 'reader/composites/pin']) {
        final res = await runInProcess(fx, ['add-connector', name, '--force']);
        expect(res.exitCode, 0, reason: res.stderr);
        expect(
          fx.read('app/lib/connectors/pin_connector.dart'),
          contains("import 'package:ui/reader/composites/pin.dart';"),
        );
      }
      final gone = await runInProcess(fx, [
        'remove',
        'pin',
        '--kind',
        'widget',
        '--apply',
      ]);
      expect(gone.exitCode, 0, reason: gone.stderr);
      expect(
        fx.file('ui/lib/reader/composites/pin.dart').existsSync(),
        isFalse,
      );
    });
  });
}
