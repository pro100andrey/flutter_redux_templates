import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/scaffold/package_kind.dart';
import 'package:tools/src/skills/skill_gen.dart';

import 'support/paths.dart';

/// `.claude/skills/frx/` must be what the CLI's commands currently say, and
/// what it says must be true of them.
///
/// The skill is a derived artifact, like `docs/flows` and the embedded
/// template: a command is added or renamed, and the text that tells an agent
/// about it is one commit behind until it is regenerated.
///
/// `doctor` compares a *project's* copy (`checkSkills`). What stays here is
/// what only this repository can assert: that the copy *committed* to it is
/// current, which is a claim about a commit rather than about a working tree,
/// and that the authored half names commands and flags that exist.
void main() {
  final runner = FrxRunner();
  final gen = SkillGen(runner.visibleCommands);

  /// Every combination of packages a project can lack.
  final projects = [
    for (var bits = 0; bits < 1 << PackageKind.values.length; bits++)
      {
        for (final kind in PackageKind.values)
          if (bits & (1 << kind.index) != 0) kind,
      },
  ];

  String page([Set<PackageKind> without = const {}]) =>
      gen.generate(without: without)['.claude/skills/frx/SKILL.md']!;

  test('.claude/skills matches the CLI commands', () {
    const regen = 'Regenerate it: cd tools && dart run :xtask skills';
    final fresh = gen.files();

    // Named before compared, so a failure says which text rather than "some
    // file differs". Every file, so one that is no longer generated — a skill
    // of its own, a reference of this one — cannot stay behind.
    final skillsDir = Directory(p.join(repoRoot, '.claude', 'skills'));
    final onDisk = {
      for (final e in skillsDir.listSync(recursive: true))
        if (e is File) p.split(p.relative(e.path, from: repoRoot)).join('/'),
    };
    expect(onDisk.difference(fresh.keys.toSet()), isEmpty, reason: regen);
    expect(fresh.keys.toSet().difference(onDisk), isEmpty, reason: regen);

    // The manifest too, and above all its `version:` stamp — the one line a
    // version bump changes and no other text does. Doctor skips manifest-only
    // drift on purpose, so this is the only check that sees it; v0.3.0 and
    // v0.3.1 each shipped the version before.
    for (final entry in fresh.entries) {
      final actual = File(p.join(repoRoot, entry.key)).readAsStringSync();
      expect(actual, entry.value, reason: '${entry.key} is stale. $regen');
    }
  });

  test('every command an agent reaches for has a row', () {
    // `create` makes the project this runs in, `upgrade` replaces the tool the
    // agent is running, and `update-skills` writes the table itself — choosing
    // when is the operator's call, not a step in wiring a feature.
    const notReachedForMidTask = {'create', 'upgrade', 'update-skills'};

    // The first cell may hold a `|`-free need only; the command starts the
    // second one.
    final rows = {
      for (final m in RegExp(
        r'^\| [^|]+ \| `frx ([a-z-]+)',
        multiLine: true,
      ).allMatches(page({...PackageKind.values}) + page()))
        m.group(1)!,
    };

    expect(
      rows,
      {for (final c in runner.visibleCommands) c.name}
        ..removeAll(notReachedForMidTask),
      reason:
          'A command exists with no row and no stated reason to lack one, or a '
          'row names no command. Rows are in command_row.dart.',
    );
  });

  test('a command with nowhere to write has no row', () {
    expect(page(), contains('`frx add-retrofit'));
    expect(page(), contains('`frx add-model'));
    // Nothing is missing, so there is nothing to add.
    expect(page(), isNot(contains('`frx add-package')));

    final noHttp = page({PackageKind.httpClient});
    expect(noHttp, isNot(contains('`frx add-retrofit')));
    expect(noHttp, contains('`frx add-model'));
    expect(noHttp, contains('made without: `http_client` | `frx add-package'));
  });

  test('the order the packages are named in changes nothing', () {
    // `create` passes them as they were typed and `doctor` as they are
    // declared, so a text that repeats the order is reported in a project
    // nobody has touched.
    for (final without in projects) {
      final expected = gen.generate(without: without);
      for (final order in _ordersOf(without.toList())) {
        expect(
          gen.generate(without: {...order}),
          expected,
          reason: order.map((k) => k.dir).join(','),
        );
      }
    }
  });

  test('every link leads to a text, and every text is linked', () {
    for (final without in projects) {
      final files = gen.generate(without: without);
      final linked = <String>{};
      for (final MapEntry(key: path, value: text) in files.entries) {
        for (final m in RegExp(r'\]\(([^)]+)\)').allMatches(text)) {
          final target = p.posix.normalize(
            p.posix.join(p.posix.dirname(path), m.group(1)),
          );
          expect(files, contains(target), reason: '$path, without $without');
          linked.add(target);
        }
      }
      expect(
        files.keys.where((f) => !f.endsWith('SKILL.md')).toSet(),
        linked,
        reason: 'without $without',
      );
    }
  });

  test('every command and flag a text names exists', () {
    // The flags used to be printed from the parser. Written by hand now, they
    // are what can go stale — one of the old texts told `add-widget` to
    // preview by leaving out `--apply`, a flag it never had.
    final commands = {
      for (final c in runner.visibleCommands)
        for (final name in [c.name, ...c.aliases]) name: c,
    };
    final everyFlag = {
      for (final c in commands.values) ...c.argParser.options.keys,
    };
    bool takes(Command<int> c, String flag) =>
        c.argParser.options.containsKey(flag) ||
        flag.startsWith('no-') &&
            (c.argParser.options[flag.substring(3)]?.negatable ?? false);

    final files = gen.generate(without: {PackageKind.storage});
    for (final MapEntry(key: path, value: text) in files.entries) {
      final prose = text.replaceAll(
        RegExp('^ *```.*?^ *```', multiLine: true, dotAll: true),
        '',
      );
      for (final span in RegExp('`([^`]+)`').allMatches(prose)) {
        final code = span.group(1)!.replaceAll(RegExp(r'\s+'), ' ');
        final reason = '`$code` in $path';
        final name = RegExp('^frx ([a-z-]+)').firstMatch(code)?.group(1);
        final command = commands[name];
        if (name != null && name != 'help' && name != 'create') {
          expect(command, isNotNull, reason: reason);
        }
        for (final m in RegExp('--([a-z][a-z-]*)').allMatches(code)) {
          final flag = m.group(1)!;
          expect(
            command == null
                ? commands.values.any((c) => takes(c, flag)) ||
                      everyFlag.contains(flag)
                : takes(command, flag),
            isTrue,
            reason: reason,
          );
        }
      }
    }
  });

  test(
    'its description is what every session pays, so it is one, and short',
    () {
      final frontmatter = page().split('---\n')[1];
      expect(gen.generate().keys.where((f) => f.endsWith('SKILL.md')), [
        '.claude/skills/frx/SKILL.md',
      ]);
      expect(frontmatter.length, lessThan(700));
      // A skill with `paths:` is left out of the list until a matching file has
      // been opened, which is the opposite of what it looks like.
      expect(frontmatter, isNot(contains('paths:')));
    },
  );

  group('a text says a thing once, and says it right', () {
    test('the WaitingAction-last rule is stated once', () {
      // Stated in the context and again in a trap, the two disagreed: one said
      // several mixins end the `after()` chain, the other that none has since
      // async_redux 28.3.1.
      final all = gen.generate().values.join();
      expect('goes **last**'.allMatches(all), hasLength(1));
      expect(all, isNot(contains('several of them end')));
    });

    test('package.md lists every package there is to add', () {
      final text = gen.generate(
        without: {PackageKind.models},
      )['.claude/skills/frx/references/package.md']!;
      for (final kind in PackageKind.values) {
        expect(text, contains('| `${kind.dir}` | ${kind.summary} |'));
      }
    });
  });
}

/// [items] in every order there is.
Iterable<List<T>> _ordersOf<T>(List<T> items) sync* {
  if (items.isEmpty) {
    yield const [];
  }
  for (final first in items) {
    for (final rest in _ordersOf([...items]..remove(first))) {
      yield [first, ...rest];
    }
  }
}
