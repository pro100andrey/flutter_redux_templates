// The live watch is stood up through `sh`, and found in a process table read
// the POSIX way; a Windows runner has neither.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:test/test.dart';
import 'package:tools/src/audit/finding.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/commands/doctor_repair.dart';
import 'package:tools/src/skills/skill_gen.dart';
import 'package:tools/src/util/console.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/temp_tree.dart';

/// `doctor --fix` regenerating missing parts while a watch is running.
///
/// A second build_runner asks a running one to exit, so a repair that builds
/// beside a live watch stops the developer's watch to fix a finding the watch
/// was about to fix itself. Every writing command stands down for one; the
/// audit's repair has to as well.
void main() {
  late TempTree tree;
  late Process watch;

  setUp(() async {
    tree = TempTree('frx_doctor_repair_')
      ..put(FrxWorkspace.marker, '// router\n')
      ..put('business/pubspec.yaml', 'name: business\n');

    // `... build_runner_live.sh watch`, run from the repo and parented by this
    // live test process: the shape of a developer's watch over this tree.
    final script = tree.put('build_runner_live.sh', 'sleep 20\n');
    watch = await Process.start('sh', [
      script.path,
      'watch',
    ], workingDirectory: tree.root.path);
    // Registered after the tree's, so it runs first: the watch goes before
    // the directory it runs in.
    addTearDown(() => watch.kill(ProcessSignal.sigkill));
    await Future<void>.delayed(const Duration(milliseconds: 400));
  });

  test('a missing part is handed to the running watch, not built', () async {
    final captured = CapturedConsole();
    await withConsole(
      captured,
      () => repair(
        FrxWorkspace(tree.root),
        const [BuildRunnerFix('business')],
        skillGen: SkillGen(FrxRunner().visibleCommands),
      ),
    );

    expect(
      captured.output,
      allOf(contains('watch is running'), contains('pid ${watch.pid}')),
    );
    expect(captured.errors, isNot(contains('build_runner failed')));
  });

  test(
    'the re-check reports a handed-off part as pending, not as a failure',
    () async {
      // The fixture's states and router declare parts nothing has generated.
      // The re-check ran the moment the build was handed off, found the same
      // parts absent, and exited 1 as though the fix had failed.
      final fx = Fixture.create();
      addTearDown(fx.dispose);
      final script = fx.put('build_runner_live.sh', 'sleep 20\n');
      final ownWatch = await Process.start('sh', [
        script.path,
        'watch',
      ], workingDirectory: fx.root.path);
      addTearDown(() => ownWatch.kill(ProcessSignal.sigkill));
      await Future<void>.delayed(const Duration(milliseconds: 400));

      final res = await runInProcess(fx, ['doctor', '--fix']);
      final recheck = res.stdout.substring(res.stdout.indexOf('Re-checking'));
      expect(recheck, contains('pending: handed to the running build_runner'));
      expect(recheck, isNot(contains('✗')), reason: recheck);
      expect(res.exitCode, 0, reason: res.stdout);
    },
  );
}
