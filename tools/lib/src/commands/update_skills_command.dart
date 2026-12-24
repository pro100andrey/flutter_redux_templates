import 'package:args/args.dart';

import '../engine/changeset.dart';
import '../skills/skill_gen.dart';
import '../util/console.dart';
import '../workspace/frx_workspace.dart';
import 'frx_command.dart';
import 'writing_command.dart';

/// Rewrites `.claude/skills/` from the CLI that is running.
///
/// A project arrives with the skill of whichever frx made it. The generator is
/// inside every installed binary, so this is how a project asks a newer one.
///
/// **It removes what an older frx wrote**: up to 0.4.0 that was a skill per
/// command, twenty-six directories, every one of them in the manifest.
///
/// **It edits rather than creates**, which is not a detail. Every file it
/// writes is one it wrote last time, so routing them through the overwrite
/// guard would demand `--force` on a command whose whole job is to overwrite —
/// and would hide the thing worth seeing, which is `--diff` of what a newer frx
/// says differently.
class UpdateSkillsCommand extends WritingCommand {
  // `--force` would mean nothing here: nothing is refused for existing.
  @override
  WriteFlags get flags => const WriteFlags(force: false, diff: true);

  // `WritingCommand` mixes in `NameArg`, whose default is a single `<name>`.
  // This one names nothing: the tree it writes is the whole tree.
  @override
  List<String> get positionals => const [];

  @override
  String get name => 'update-skills';

  @override
  String get description =>
      "Rewrite .claude/skills/ from this frx's own commands.";

  @override
  String get invocation => 'frx update-skills [--dry-run]';

  @override
  List<String> get aliases => ['us'];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final owned = SkillGen.ownedIn(repo.claudeSkills);
    final changes = Changeset(
      SkillGen(runner!.visibleCommands).changesIn(repo),
    );
    // `Changeset.changes` hands out a copy; one is enough for two counts.
    final planned = changes.changes;
    final texts = planned.where((c) => c.path.endsWith('.md')).length;
    final retired = planned.whereType<DeleteDirectory>().length;

    return WritePlan(
      changes: changes,
      header: 'Skill "${SkillGen.directory}" for frx ${SkillGen.version}',
      narrate: () {
        if (changes.isEmpty) {
          console.out.writeln('  Already current — nothing to do.');
          return;
        }
        if (owned.version != null && owned.version != SkillGen.version) {
          console.out.writeln(
            '  Written by frx ${owned.version}; this is ${SkillGen.version}.',
          );
        }
        console.out.writeln(
          texts == 0 && retired == 0
              ? '  The skill is current; only the manifest moved.'
              : '  $texts file(s) of it change'
                    '${retired == 0 ? '' : '; $retired skill(s) an older frx '
                              'wrote go'}.',
        );
      },
      closing: changes.isEmpty
          ? null
          : 'The skill is what an agent reads before it writes. Re-run this '
                'after every frx upgrade.',
    );
  }
}
