import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// The Material import of a generated file: `material_ui` where the package it
/// lands in declares it, and Flutter's own copy where it does not.
void main() {
  final fx = useFixture();

  const flutter = "import 'package:flutter/material.dart';";
  const standalone = "import 'package:material_ui/material_ui.dart';";
  const router = 'app/lib/navigation/app_router.dart';
  const page = 'ui/lib/pages/item_page.dart';
  const connector = 'app/lib/connectors/item_page_connector.dart';

  void declareMaterialUi(String package) => fx
      .file('$package/pubspec.yaml')
      .writeAsStringSync('name: $package\ndependencies:\n  material_ui: any\n');

  test('a project that has not moved keeps the import it has', () async {
    expect(
      (await runInProcess(fx, [
        'add-page',
        'item',
        '-p',
        'id:String',
      ])).exitCode,
      0,
    );

    expect(fx.read(page), contains(flutter));
    expect(fx.read(connector), contains(flutter));
    expect(fx.read(router), contains(flutter));
  });

  test('each package is asked about its own pubspec', () async {
    declareMaterialUi('ui');
    expect(
      (await runInProcess(fx, [
        'add-page',
        'item',
        '-p',
        'id:String',
      ])).exitCode,
      0,
    );

    expect(fx.read(page), contains(standalone));
    expect(fx.read(connector), contains(flutter));
  });

  test("remove takes back the router's import, whichever it is", () async {
    declareMaterialUi('app');
    final before = fx.read(router);
    expect(
      (await runInProcess(fx, [
        'add-page',
        'item',
        '-p',
        'id:String',
      ])).exitCode,
      0,
    );
    expect(fx.read(router), contains(standalone));

    expect((await runInProcess(fx, ['remove', 'item', '--apply'])).exitCode, 0);
    expect(fx.read(router), before);
  });

  test('a widget and a theme extension follow the ui package', () async {
    declareMaterialUi('ui');
    fx.file('ui/lib/tiles/.gitkeep').createSync(recursive: true);
    expect(
      (await runInProcess(fx, [
        'add-widget',
        'note',
        '--dir',
        'tiles',
      ])).exitCode,
      0,
    );
    expect(
      (await runInProcess(fx, ['add-theme-extension', 'gaps'])).exitCode,
      0,
    );

    expect(fx.read('ui/lib/theme/extensions/gaps.dart'), contains(standalone));
    expect(fx.read('ui/lib/tiles/note.dart'), contains(standalone));
  });
}
