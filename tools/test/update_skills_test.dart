import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/scaffold/package_kind.dart';
import 'package:tools/src/skills/skill_gen.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `frx update-skills` — how a project gets the skill of the frx it runs — and
/// the ownership manifest that lets an older frx's skills be swept safely.
void main() {
  final fx = useFixture();

  // The fixture carries two of the three optional packages. The table names
  // what is missing, so here nothing is, until a test takes one out.
  setUp(() => fx.put('storage/pubspec.yaml', 'name: storage\n'));

  final page = p.posix.join('.claude', 'skills', 'frx', 'SKILL.md');
  final manifest = p.posix.join('.claude', 'skills', SkillGen.manifestName);

  Future<void> update() async {
    final r = await runInProcess(fx, ['update-skills', '--no-format']);
    expect(r.exitCode, 0, reason: r.stderr);
  }

  /// The skill findings `doctor` has about the fixture.
  Future<List<Map<String, dynamic>>> findings() async {
    final out = (await runInProcess(fx, ['doctor', '--json'])).stdout;
    final all = (jsonDecode(out) as Map<String, dynamic>)['findings'] as List;
    return [
      for (final f in all.cast<Map<String, dynamic>>())
        if ('${f['message']}'.contains('.claude/skills')) f,
    ];
  }

  test('writes the skill and the manifest into a project with none', () async {
    await update();

    final expected = SkillGen(FrxRunner().visibleCommands).files();
    for (final MapEntry(key: path, value: content) in expected.entries) {
      expect(fx.read(path), content, reason: path);
    }
    final owned = SkillGen.ownedIn(Directory(fx.path('.claude/skills')));
    expect(owned.version, SkillGen.version);
    expect(owned.directories, {'frx'});
  });

  test('running it twice writes nothing the second time', () async {
    await update();
    final again = await runInProcess(fx, ['update-skills', '--no-format']);

    expect(again.exitCode, 0, reason: again.stderr);
    expect(again.stdout, contains('Already current'));
  });

  test('rewrites a text that a newer frx says differently', () async {
    await update();
    fx.put(page, 'stale\n');

    await update();

    expect(fx.read(page), contains('name: frx'));
  });

  group('the manifest decides what may be swept', () {
    test('the skills an older frx wrote go, and only those', () async {
      // The tree frx 0.4.0 left: a skill per command, all of them listed, and
      // beside them one the project wrote — here under a name that looks like
      // frx's, which is why the name decides nothing.
      const old = ['frx-add-field', 'frx-graph', 'wiring-artifacts'];
      for (final name in [...old, 'frx-house-style']) {
        fx.put('.claude/skills/$name/SKILL.md', '# $name\n');
      }
      fx.put(manifest, 'version: 0.4.0\n${old.join('\n')}\n');

      await update();

      for (final name in old) {
        expect(
          Directory(fx.path('.claude/skills/$name')).existsSync(),
          isFalse,
          reason: name,
        );
      }
      expect(
        fx.read('.claude/skills/frx-house-style/SKILL.md'),
        '# frx-house-style\n',
      );
      expect(fx.read(page), contains('name: frx'));
    });

    test('a text this frx no longer writes goes too', () async {
      await update();
      fx
        ..put('.claude/skills/frx/references/gone.md', '# gone\n')
        // Not a text: an OS leaves these, and nobody is misled by one.
        ..put('.claude/skills/frx/.DS_Store', 'x');

      expect(await findings(), hasLength(1));
      await update();

      expect(
        fx.file('.claude/skills/frx/references/gone.md').existsSync(),
        isFalse,
      );
      expect(fx.file('.claude/skills/frx/.DS_Store').existsSync(), isTrue);
      expect(await findings(), isEmpty);
    });

    test("a skill called frx that is the project's own is refused", () async {
      fx
        ..put(page, '# ours\n')
        ..put(manifest, 'version: 0.4.0\nfrx-graph\n');

      final r = await runInProcess(fx, ['update-skills', '--no-format']);

      expect(r.exitCode, 70);
      expect(r.stderr, contains('does not list it, so it is yours'));
      expect(fx.read(page), '# ours\n');
      final found = (await findings()).single;
      expect(found['message'], contains('Rename it'));
      expect(found['fix'], isNull);
    });
  });

  group('the table follows the packages of the project', () {
    void prune(PackageKind kind) =>
        Directory(fx.path(kind.dir)).deleteSync(recursive: true);

    test('no package, no row for what writes into it', () async {
      prune(PackageKind.httpClient);
      await update();

      expect(fx.read(page), isNot(contains('add-retrofit')));
      expect(fx.read(page), contains('frx add-package'));
      expect(await findings(), isEmpty);
    });

    test('add-package brings its rows along', () async {
      prune(PackageKind.httpClient);
      await update();

      final r = await runInProcess(fx, ['add-package', 'http_client']);

      expect(r.exitCode, 0, reason: r.stderr);
      expect(fx.read(page), contains('frx add-retrofit'));
      expect(fx.read(page), isNot(contains('frx add-package <kind>')));
      expect(await findings(), isEmpty);
    });

    test('and leaves a tree that is not current to doctor', () async {
      prune(PackageKind.httpClient);
      await update();
      fx.put(page, 'edited by hand\n');

      final r = await runInProcess(fx, ['add-package', 'http_client']);

      expect(r.exitCode, 0, reason: r.stderr);
      expect(fx.read(page), 'edited by hand\n');
      expect(await findings(), hasLength(1));
    });

    test('and writes no skill into a project that has none', () async {
      prune(PackageKind.httpClient);

      final r = await runInProcess(fx, ['add-package', 'http_client']);

      expect(r.exitCode, 0, reason: r.stderr);
      expect(fx.file(page).existsSync(), isFalse);
    });

    test('a package gone since is reported', () async {
      await update();
      prune(PackageKind.httpClient);

      expect(
        (await findings()).single['message'],
        contains('a package has come or gone since'),
      );
    });
  });

  group('doctor', () {
    test('says nothing about a project that has never had skills', () async {
      expect(await findings(), isEmpty);
    });

    test('reports a hand-edited skill, and names the remedy', () async {
      await update();
      fx.put(page, 'edited by hand\n');

      expect((await findings()).single['fix'], 'skills');
    });

    test('--fix brings it back', () async {
      await update();
      fx.put(page, 'edited by hand\n');

      await runInProcess(fx, ['doctor', '--fix']);

      // Not the exit code: `--fix` also runs build_runner for the missing
      // generated parts a fixture necessarily has, and a fixture has no
      // resolution for it to run against. What is under test is that the
      // remedy reached the skill, which it does last and independently.
      expect(fx.read(page), contains('name: frx'));
    });
  });
}
