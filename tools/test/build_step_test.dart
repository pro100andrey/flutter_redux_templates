// The decoy watches are stood up through `sh`, and the process table they are
// found in is read the POSIX way; a Windows runner has neither.
@TestOn('!windows')
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/engine/build_step.dart';
import 'package:tools/src/engine/dart_process.dart';
import 'package:tools/src/engine/format.dart';
import 'package:tools/src/util/console.dart';
import 'package:tools/src/util/exit_codes.dart';

import 'support/temp_tree.dart';

/// A second build_runner asks a running one to exit, so every path through
/// [runBuild] has to stand down while a watch is up.
void main() {
  // A root no build could succeed in: if the watch guard fails to
  // short-circuit, the spawned `dart run build_runner build` exits non-zero and
  // the test sees it.
  BuildStep step() =>
      BuildStep.build('/frx-nonexistent', nextHint: 'regenerate the parts');

  test('a running watch short-circuits an explicit --build-runner', () async {
    final built = await runBuild(step(), enabled: true, watching: true);
    expect(built.code, 0, reason: 'the build must be skipped, not attempted');
    expect(built.ran, isFalse);
    // The fact the machine write format reports: an agent needs to know the
    // build was handed over at the moment it acts, not when it audits later.
    expect(built.handedToWatch, isTrue);
  });

  test('a running watch also suppresses the copy-paste hint', () async {
    final built = await runBuild(step(), enabled: false, watching: true);
    expect(built.code, 0);
    expect(built.handedToWatch, isTrue);
  });

  test('without a watch, opting out still only hints', () async {
    final built = await runBuild(step(), enabled: false, watching: false);
    expect(built.code, 0);
    expect(built.ran, isFalse);
    expect(built.handedToWatch, isFalse);
  });

  test('detection answers without throwing', () {
    expect(buildRunnerWatchPid(), anyOf(isNull, isA<int>()));
  });

  /// Starts a decoy whose command line matches the scan —
  /// `… build_runner_decoy.sh watch`, `watch` as the token after the
  /// build_runner one — from a shell that exits at once: the shape a watch
  /// takes once whoever started it is gone.
  ///
  /// It orphans a *real* process rather than stubbing the answer, which is what
  /// makes it worth running: the first cut split on `ppid <= 1` and failed on
  /// any machine with a subreaper between the process and init — `systemd
  /// --user` reparents an orphan to the user manager, whose pid is not 1. So
  /// what is asserted below is the behaviour, not the mechanism.
  ///
  /// [output] is where it prints, in shell. The tree it runs in comes back with
  /// it, so a test can ask about this one and not about the developer's own.
  Future<({int pid, String root})> abandon(String output) async {
    final tree = TempTree('frx_abandoned_');
    final script = tree.put('build_runner_decoy.sh', 'sleep 20\n');
    await Process.run('sh', [
      '-c',
      '{ nohup sh ${script.path} watch 2>/dev/null & echo \$! >pid; } $output',
    ], workingDirectory: tree.root.path);
    final decoy = int.parse(
      File(p.join(tree.root.path, 'pid')).readAsStringSync().trim(),
    );
    addTearDown(() => Process.runSync('kill', ['-9', '$decoy']));
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(
      Process.runSync('pgrep', ['-f', 'build_runner[^ ]* watch']).stdout,
      contains('$decoy'),
      reason: 'the decoy must match the scan, or this proves nothing',
    );
    return (pid: decoy, root: tree.root.path);
  }

  test('an orphaned watch is not mistaken for a live one', () async {
    // Nobody reads what it prints, as when its terminal or IDE died — the case
    // that made the first cut of this guard skip builds nobody was going to
    // run.
    final decoy = await abandon('| true');

    expect(
      buildRunnerWatchPid(within: decoy.root),
      isNull,
      reason: 'an orphan must not count as a live watch',
    );
    // The same process doctor reports: skipped as a build partner precisely
    // because it does no work, so someone has to be told it is there.
    expect(
      orphanedBuildRunnerWatchPids(within: decoy.root),
      [decoy.pid],
      reason: 'an orphan must still be findable, to be reported',
    );
  }, testOn: 'posix');

  // An agent's background watch, or one under `nohup`. It goes on generating,
  // and frx building over it is what would stop it.
  for (final (name, output, os) in [
    ('a file', '>/dev/null', 'mac-os || linux'),
    ('a pipe somebody reads', '| sleep 20 >/dev/null 2>&1 &', 'linux'),
  ]) {
    test('an abandoned watch that prints to $name is live', () async {
      final decoy = await abandon(output);

      expect(orphanedBuildRunnerWatchPids(within: decoy.root), isEmpty);
      expect(buildRunnerWatchPid(within: decoy.root), decoy.pid);
    }, testOn: os);
  }

  test('a watch whose launcher is alive is live, and not an orphan', () async {
    // The other half, and the one that must not regress while the orphan case
    // is being fixed: this process is the decoy's parent and is very much
    // alive, so frx has to stand down for it.
    final script = File(
      p.join(Directory.systemTemp.path, 'build_runner_live.sh'),
    )..writeAsStringSync('sleep 20\n');
    final live = await Process.start('sh', [script.path, 'watch']);
    addTearDown(() {
      live.kill(ProcessSignal.sigkill);
      if (script.existsSync()) {
        script.deleteSync();
      }
    });
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(
      orphanedBuildRunnerWatchPids(),
      isNot(contains(live.pid)),
      reason: 'its parent is this test process, which is running',
    );
    expect(buildRunnerWatchPid(), isNotNull);
  }, testOn: 'posix');

  test("a watch in another tree is not this tree's build", () async {
    // What a probe project measured: a `-b` run stood down for a watch
    // running in a different repository two directories away, reported
    // "handing the build to it", exited 0, and generated nothing here.
    final elsewhere = TempTree('frx_other_');
    final script = elsewhere.put('build_runner_far.sh', 'sleep 20\n');
    final live = await Process.start('sh', [
      script.path,
      'watch',
    ], workingDirectory: elsewhere.root.path);
    // Registered after the tree's, so it runs first: the watch goes before
    // the directory it runs in.
    addTearDown(() => live.kill(ProcessSignal.sigkill));
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(
      buildRunnerWatchPid(),
      isNotNull,
      reason: 'unscoped, it is still a running watch',
    );
    expect(
      buildRunnerWatchPid(within: Directory.current.path),
      isNot(live.pid),
      reason: 'it is watching somewhere else, so it is not our build partner',
    );
    expect(
      buildRunnerWatchPid(within: elsewhere.root.path),
      live.pid,
      reason: 'and it is very much the build partner of the tree it is in',
    );
  }, testOn: 'mac-os || linux');

  test('a command that merely mentions both words is not a watch', () async {
    // `tail -f build_runner-watch.log` and friends: the words are there, the
    // shape is not. Counting one as a live watch would make frx refuse to
    // build and name an unrelated pid.
    final log = File(
      p.join(Directory.systemTemp.path, 'build_runner-watch.log'),
    )..writeAsStringSync('');
    final spawn =
        'nohup tail -f ${log.path}'
        r' >/dev/null 2>&1 & echo $!';
    final started = await Process.run('sh', ['-c', spawn]);
    final impostor = int.parse((started.stdout as String).trim());
    addTearDown(() {
      Process.runSync('kill', ['-9', '$impostor']);
      if (log.existsSync()) {
        log.deleteSync();
      }
    });
    await Future<void>.delayed(const Duration(milliseconds: 400));

    expect(buildRunnerWatchPid(), isNot(impostor));
    expect(orphanedBuildRunnerWatchPids(), isNot(contains(impostor)));
  }, testOn: 'posix');

  group('when dart cannot be started', () {
    // Both run after the tree is written. A ProcessException escaping from
    // here is a stack trace and exit 255 over a write that succeeded — which
    // is what a Flutter-only Windows install got, whose `dart` is a batch file
    // `CreateProcess` cannot start.
    const missing = DartTool('/frx-nonexistent/dart');

    test('a format is a warning over files already written', () async {
      final captured = CapturedConsole();
      await withDartTool(
        missing,
        () => withConsole(
          captured,
          () => formatFiles(['lib/a.dart'], enabled: true),
        ),
      );
      expect(captured.errors, contains('⚠'));
      expect(captured.errors, contains('/frx-nonexistent/dart'));
    });

    test('a build is a failed result, not a throw', () async {
      // Thrown, it took the write's report with it: no `--json` object over a
      // changeset that had landed, and `doctor --fix` abandoning the repairs
      // after it.
      final built = await withDartTool(
        missing,
        () => runBuild(step(), enabled: true, watching: false),
      );
      expect(built.code, exitFailure);
      expect(built.ran, isFalse);
      expect(built.error, contains('/frx-nonexistent/dart'));
    });
  });

  group('with a stand-in dart', () {
    late TempTree tree;
    late File log;

    /// An executable that records each command line it is given, one per
    /// line, then runs [then].
    DartTool standIn({String then = 'exit 0', int? lineLimit}) {
      final script = tree.put(
        'dart',
        '#!/bin/sh\necho "\$@" >> "${log.path}"\n$then\n',
      );
      Process.runSync('chmod', ['+x', script.path]);
      return DartTool(script.path, lineLimit: lineLimit);
    }

    setUp(() {
      tree = TempTree('frx_dart_stand_in_');
      log = tree.file('calls.log');
    });

    test(
      'a format too long for one command line is split into several',
      () async {
        final files = [for (var i = 0; i < 40; i++) 'lib/some/file_$i.dart'];

        await withDartTool(
          standIn(lineLimit: 300),
          () => formatFiles(files, enabled: true),
        );

        final calls = log.readAsLinesSync();
        expect(calls.length, greaterThan(1));
        expect(calls.every((c) => c.startsWith('format ')), isTrue);
        expect(
          calls.expand((c) => c.split(' ').skip(1)).toList(),
          files,
          reason: 'every file formatted once, and in order',
        );
      },
    );

    test("a build that ran and failed keeps build_runner's code", () async {
      final built = await withDartTool(
        standIn(then: 'exit 3'),
        () => runBuild(
          BuildStep.build(tree.root.path, nextHint: 'regenerate the parts'),
          enabled: true,
          watching: false,
          report: false,
        ),
      );
      expect(built.code, 3);
      expect(built.ran, isTrue);
      expect(built.error, contains('exit 3'));
    });

    test('a machine-asked build gives the child no stdin to wait on', () async {
      // `cat` reads until end of input. With stdin left open it never sees
      // one, and the build never ends.
      final built = await withDartTool(
        standIn(then: 'cat >/dev/null'),
        () => runBuild(
          BuildStep.build(tree.root.path, nextHint: 'regenerate the parts'),
          enabled: true,
          watching: false,
          report: false,
        ),
      ).timeout(const Duration(seconds: 10));

      expect(built.code, 0);
      expect(built.ran, isTrue);
    });
  });
}
