import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';
import 'package:tools/src/engine/dart_process.dart';
import 'package:tools/src/engine/watch_supervision.dart';
import 'package:tools/src/util/refusal.dart';

/// Where a signal aimed at `build_runner watch` has to land.
///
/// The whole of this was measured, not reasoned: `dart run build_runner watch`
/// is a *launcher* that compiles the build script and runs it as a child
/// (`dartaotruntime`), and only that child installs build_runner's `SIGINT`
/// handler. Two `SIGINT`s sent to the launcher's pid left both processes
/// running; one sent to the process group ended both. Anything here that aims
/// at the launcher alone is a guard that reports success and does nothing — the
/// failure this module exists to prevent.
void main() {
  group('when we lead the child’s process group', () {
    // An interactive shell puts `frx watch` in its own group, so the group is
    // exactly the launcher and the build script. Signalling it is precise.
    List<List<String>> plan(String signal) => WatchSupervision.signalPlan(
      selfPid: 100,
      childPid: 101,
      childGroup: 100,
      signal: signal,
    );

    test('the group is signalled, negated the way kill(2) wants it', () {
      expect(plan('INT'), [
        ['kill', '-INT', '-100'],
      ]);
    });

    test('the escalation never uses the group — we are in it', () {
      // `kill -KILL -<us>` takes frx down with the watch: `run()`'s `finally`
      // never cancels the handlers or stops the reaper, the child's exit code
      // is never returned, and the shell reports `Killed: 9` for what the user
      // asked to be a clean stop. `INT` is safe there only because we hold a
      // handler for it.
      expect(plan('KILL'), [
        ['pkill', '-KILL', '-P', '101'],
        ['kill', '-KILL', '101'],
      ]);
    });

    test('the launcher is never signalled on its own', () {
      // The bug this pins: `kill -INT <launcher>` is silently ignored.
      expect(
        plan('INT').expand((c) => c),
        isNot(contains('101')),
        reason: 'signalling the launcher by pid does nothing',
      );
    });
  });

  group('when the group is somebody else’s', () {
    // `nohup`, CI, or a spawn from an editor: no job control, so `frx` inherits
    // the caller's group. Signalling that would reach the caller's other jobs.
    List<List<String>> plan(String signal) => WatchSupervision.signalPlan(
      selfPid: 100,
      childPid: 101,
      childGroup: 55,
      signal: signal,
    );

    test('the child and its children are named, not the group', () {
      expect(plan('INT'), [
        ['pkill', '-INT', '-P', '101'],
        ['kill', '-INT', '101'],
      ]);
    });

    test('children are signalled before the launcher', () {
      // `pkill -P` finds children of a *living* process. Kill the launcher
      // first and the build script is already reparented to init, so the second
      // command matches nothing — the escalation manufactures the very orphan
      // this module exists to prevent.
      final commands = plan('KILL').map((c) => c.first).toList();
      expect(commands.indexOf('pkill'), lessThan(commands.indexOf('kill')));
    });

    test('no negative pid is used, so no stranger is signalled', () {
      for (final command in plan('INT')) {
        for (final arg in command) {
          expect(
            arg,
            isNot(matches(r'^-\d+$')),
            reason: 'a negative pid here would signal the caller’s other jobs',
          );
        }
      }
    });

    test('the build script is reached through pkill -P', () {
      // Without this the launcher dies and the script it started is orphaned —
      // trading one orphan for another.
      expect(plan('INT').first, containsAllInOrder(['pkill', '-P', '101']));
    });
  });

  test('an unreadable group is treated as somebody else’s', () {
    // `ps` failing must not be read as "we lead it": that would send a signal
    // to a negative pid chosen from nothing.
    expect(
      WatchSupervision.signalPlan(
        selfPid: 100,
        childPid: 101,
        childGroup: null,
        signal: 'INT',
      ).last,
      ['kill', '-INT', '101'],
    );
  });

  group('the reaper line', () {
    test('carries the same aim, as shell', () {
      expect(
        WatchSupervision.reaperAim(
          selfPid: 100,
          childPid: 101,
          childGroup: 100,
        ),
        'kill -INT -100 2>/dev/null',
      );
    });

    test('chains both commands when the group is not ours', () {
      expect(
        WatchSupervision.reaperAim(selfPid: 100, childPid: 101, childGroup: 55),
        'pkill -INT -P 101 2>/dev/null; kill -INT 101 2>/dev/null',
      );
    });

    test('never escalates to KILL', () {
      // The reaper runs unattended, after we are gone. A watch has a lock to
      // release; build_runner uses `-9` in its own reaper because it is killing
      // a build script, which is a different thing.
      for (final group in [100, 55]) {
        expect(
          WatchSupervision.reaperAim(
            selfPid: 100,
            childPid: 101,
            childGroup: group,
          ),
          isNot(contains('KILL')),
        );
      }
    });

    test('silences its own errors', () {
      // By the time it fires the watch may already be gone, and it has no
      // terminal left to complain into.
      expect(
        WatchSupervision.reaperAim(selfPid: 1, childPid: 2, childGroup: null),
        allOf(contains('2>/dev/null'), isNot(contains('echo'))),
      );
    });
  });

  group('the signals this process receives', () {
    // `_stop` interrupts the child's whole group when we lead it, and we are
    // in that group: every stop sends *us* a SIGINT too. Counted as a key
    // press, one SIGTERM plus one real Ctrl-C — or two SIGTERMs — reached the
    // escape hatch, and the second stop sent build_runner the second SIGINT it
    // treats as a hard exit.
    late List<bool> stops;
    late int giveUps;
    late Completer<void> draining;
    late SignalPolicy policy;

    SignalPolicy policyOf({bool echoes = true}) => SignalPolicy(
      stop: ({required interrupt}) {
        stops.add(interrupt);
        return draining.future;
      },
      giveUp: () => giveUps++,
      echoes: echoes,
    );

    setUp(() {
      stops = [];
      giveUps = 0;
      // A drain still running unless a test ends it: the state a Ctrl-C
      // arrives in.
      draining = Completer<void>();
      policy = policyOf();
    });

    test('one Ctrl-C lets the watch drain', () {
      policy.interrupt();
      expect(giveUps, 0);
    });

    test('a second Ctrl-C is the way out of a wedged watch', () {
      policy
        ..interrupt()
        ..interrupt();
      expect(giveUps, 1);
    });

    test('a stop asked for twice is carried out once', () async {
      draining.complete();
      final first = policy.terminate();
      final second = policy.terminate();
      await Future.wait([first, second]);
      expect(stops, hasLength(1), reason: 'a second SIGINT hard-exits it');
      expect(identical(first, second), isTrue);
    });

    test('the interrupt a stop sends ourselves is not a key press', () {
      unawaited(policy.terminate());
      policy
        ..interrupt() // our own, from `kill -INT -<group>`
        ..interrupt(); // a real Ctrl-C while the drain runs
      expect(giveUps, 0, reason: 'one real Ctrl-C lets the drain go on');
    });

    test('a second Ctrl-C during a stop is still the way out', () {
      // The stop is bounded only as far as `kill` can be started: on an
      // image without it neither the SIGINT nor the KILL goes anywhere, and
      // a policy that ignored every Ctrl-C once a stop began left frx
      // unkillable from the keyboard.
      unawaited(policy.terminate());
      policy
        ..interrupt() // our own
        ..interrupt()
        ..interrupt();
      expect(giveUps, 1);
    });

    test('with no echo to expect, the first real Ctrl-C is counted', () {
      // Outside a group we lead, the stop names pids and sends us nothing.
      policy = policyOf(echoes: false);
      unawaited(policy.terminate());
      policy
        ..interrupt()
        ..interrupt();
      expect(giveUps, 1);
    });

    test('a stop that ran its course and left us running gives up', () async {
      draining.complete();
      await policy.terminate();
      // Still alive, so the watch did not exit after its KILL: nothing is
      // left to wait for.
      policy.interrupt();
      expect(giveUps, 1);
    });

    test('a SIGTERM after a Ctrl-C sends the watch no second SIGINT', () {
      policy.interrupt(); // the user's, which the tty sent the child too
      unawaited(policy.terminate());
      expect(stops, [false], reason: 'build_runner exits hard on a second');
    });

    test('a Ctrl-C, a SIGTERM, then a Ctrl-C is two presses', () {
      // That stop sent no SIGINT, so there is no echo for the second press to
      // be mistaken for.
      policy.interrupt();
      unawaited(policy.terminate());
      policy.interrupt();
      expect(giveUps, 1);
    });
  });

  test('the Windows reaper takes down the tree, not just the launcher', () {
    // `Stop-Process -Id <launcher>` ended `dart` and left the build script it
    // runs as a child — the orphan this module exists to prevent.
    final script = WatchSupervision.windowsReaper(selfPid: 100, childPid: 101);
    expect(script, contains('Wait-Process -Id 100'));
    expect(script, contains('taskkill /PID 101 /T /F'));
    expect(script, isNot(contains('Stop-Process')));
  });

  test('a dart that cannot be started is a refusal, not a crash', () async {
    // A Flutter-only Windows install puts `dart.bat` on PATH, which
    // `CreateProcess` cannot start: `frx watch` died on a stack trace there.
    await expectLater(
      withDartTool(
        const DartTool('/frx-nonexistent/dart'),
        () => WatchSupervision.run(const [
          'run',
          'build_runner',
          'watch',
        ], Directory.systemTemp.path),
      ),
      throwsA(
        isA<FrxRefusal>().having(
          (e) => e.message,
          'message',
          contains('/frx-nonexistent/dart'),
        ),
      ),
    );
  });
}
