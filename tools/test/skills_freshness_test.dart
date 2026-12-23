import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/scaffold/package_kind.dart';
import 'package:tools/src/skills/skill_gen.dart';

import 'support/paths.dart';

/// `.claude/skills/` must be what the CLI's commands currently say.
///
/// The skills are a derived artifact, like `docs/flows` and the embedded
/// template: a command gains a flag, or a new command is added, and the skill
/// that tells an agent about it is one commit behind until it is regenerated.
/// This is the guard that makes the generated copy trustworthy — the copy this
/// repository has already been burned by, in the editor extension, where a
/// hand-kept list of the surface drifted to eight of ten entries.
///
/// It is a test **as well as** a `doctor` check, and the division moved once.
/// The original reason for having no check — "a project made by `frx create`
/// carries the skills but not the generator, so there is nothing there to
/// re-derive them from" — stopped being true when `SkillGen` moved into `lib/`:
/// the generator is inside every installed binary, and `frx update-skills` is
/// how a project asks it. `checkSkills` is the check that fell out of that.
///
/// What stays here is what only this repository can assert: that the skills
/// *committed* to it are current, which is a claim about a commit rather than
/// about a working tree, and so belongs to CI.
void main() {
  test('.claude/skills matches the CLI commands', () {
    final fresh = SkillGen(FrxRunner().visibleCommands).generate();

    const regen = 'Regenerate them: cd tools && dart run :xtask skills';

    // Named before compared, so a failure says which skill rather than "some
    // file differs".
    final onDisk = <String>{};
    final skillsDir = Directory(p.join(repoRoot, '.claude', 'skills'));
    if (skillsDir.existsSync()) {
      for (final e in skillsDir.listSync()) {
        if (e is Directory) {
          final f = File(p.join(e.path, 'SKILL.md'));
          if (f.existsSync()) {
            onDisk.add('.claude/skills/${p.basename(e.path)}/SKILL.md');
          }
        }
      }
    }

    expect(
      onDisk.difference(fresh.keys.toSet()),
      isEmpty,
      reason:
          'Skill(s) on disk that no command generates — a command was '
          'removed or renamed. $regen',
    );
    expect(
      fresh.keys.toSet().difference(onDisk),
      isEmpty,
      reason: 'Command(s) with no skill on disk. $regen',
    );

    for (final entry in fresh.entries) {
      final actual = File(p.join(repoRoot, entry.key)).readAsStringSync();
      expect(actual, entry.value, reason: '${entry.key} is stale. $regen');
    }

    // The manifest too, and above all its `version:` stamp — the one line a
    // version bump changes and no SKILL.md does. Doctor skips manifest-only
    // drift on purpose, so this is the only check that sees it; v0.3.0 and
    // v0.3.1 each shipped the version before.
    expect(
      File(
        p.join(repoRoot, '.claude', 'skills', SkillGen.manifestName),
      ).readAsStringSync(),
      SkillGen(FrxRunner().visibleCommands).manifest(),
      reason: '.claude/skills/${SkillGen.manifestName} is stale. $regen',
    );
  });

  test('every command an agent reaches for has a skill', () {
    final generated = SkillGen(FrxRunner().visibleCommands)
        .generate()
        .keys
        .map((k) => k.split('/')[2])
        .where((n) => n.startsWith('frx-'))
        .map((n) => n.substring(4))
        .toSet();

    // The four the router names instead: `create` makes the project this runs
    // in, `new` is an interactive dialogue an agent cannot drive,
    // `completions` configures a shell, and `update-skills` writes the skills
    // themselves — a skill describing it would be the tree explaining how it
    // is regenerated, and `doctor` reports staleness anyway.
    const notReachedForMidTask = {
      'create',
      'new',
      'completions',
      'update-skills',
      // `check` is what the hook runs after a write, by itself. The router and
      // the `doctor` skill say it can be run by hand.
      'check',
      // `upgrade` replaces the tool the agent is running. Nothing mid-task is
      // improved by the executable changing under it, and choosing when to take
      // a new version is the operator's call, not a step in wiring a feature.
      'upgrade',
    };

    final runnerCommands = {
      for (final c in FrxRunner().commands.values)
        if (!c.hidden && c.name != 'help') c.name,
    }..removeAll(notReachedForMidTask);

    expect(
      runnerCommands.difference(generated),
      isEmpty,
      reason:
          'A command exists with no skill and no stated reason to lack '
          'one. Add it to the situations map in situations.dart, or to the '
          'exclusion list here with why.',
    );
  });

  group('a skill says a thing once, and says it right', () {
    String skill(String dir) => SkillGen(
      FrxRunner().visibleCommands,
    ).generate()['.claude/skills/$dir/SKILL.md']!;

    test('add-action states the WaitingAction-last rule once', () {
      // Stated in the context and again in a trap, the two disagreed: one said
      // several mixins end the `after()` chain, the other that none has since
      // async_redux 28.3.1.
      final text = skill('frx-add-action');
      expect('goes **last**'.allMatches(text), hasLength(1));
      expect(text, isNot(contains('several of them end')));
    });

    test('add-package lists every package it can create', () {
      final text = skill('frx-add-package');
      for (final kind in PackageKind.values) {
        expect(text, contains('| `${kind.dir}` | ${kind.summary} |'));
      }
    });
  });
}
