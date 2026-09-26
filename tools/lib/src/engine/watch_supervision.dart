import 'dart:async';
import 'dart:io';

import '../util/console.dart';
import '../util/refusal.dart';
import 'dart_process.dart';

/// Keeping a `build_runner watch` from outliving the process that started it.
///
/// The problem, measured rather than assumed: `frx watch` is the parent of
/// `dart run build_runner watch`, and killing `frx` leaves the child running.
/// It reparents to pid 1 and keeps going for hours regenerating nothing, which
/// looks exactly like a working setup until a generated file turns out to be
/// stale. `frx doctor` reports those, but reporting is the cure for a wound
/// already taken.
///
/// **Why the child cannot be asked to do this.** Every mechanism that makes a
/// process die with its parent needs that process's cooperation: Linux's
/// `prctl(PR_SET_PDEATHSIG)` is set by the child on itself, the portable
/// pipe/EOF idiom needs the child to read the pipe, and macOS has no
/// `PDEATHSIG` at all. We do not own build_runner's source, so none of them
/// apply — which leaves a third process watching the link from outside.
///
/// See `tools/docs/research/orphaned-child-processes.md` for the survey this is
/// built from, including the platforms and the mechanisms that were rejected.
abstract final class WatchSupervision {
  const WatchSupervision._();

  /// How long a signalled watch is given to drain before it is killed outright.
  ///
  /// It has a lock to release and a build to finish; hurrying it is how a
  /// half-written generated file happens.
  static const drainTimeout = Duration(seconds: 10);

  /// Runs `dart <args>` in [cwd] as a supervised watch, returning its exit
  /// code.
  ///
  /// Three things happen that a bare [Process.start] does not do:
  ///
  ///  * `SIGTERM` and `SIGHUP` bring the child down instead of orphaning it;
  ///  * a reaper covers the case no in-process handler can — this process being
  ///    `SIGKILL`ed, where nothing of ours runs at all;
  ///  * `SIGINT` is deliberately *not* forwarded, for the reason on
  ///    [_watchSignals].
  ///
  /// A `dart` that cannot be started is an [FrxRefusal] saying so.
  static Future<int> run(List<String> args, String cwd) async {
    final Process proc;
    try {
      proc = await startDart(
        args,
        workingDirectory: cwd,
        // Not `detached`: that calls `setsid()`, which takes the child out of
        // the terminal's foreground process group — Ctrl-C would stop reaching
        // it — and puts it in its own session, which is exactly the shape
        // frx's own orphan detector reads as dead.
        mode: ProcessStartMode.inheritStdio,
      );
    } on ProcessException catch (e) {
      throw FrxRefusal(
        'build_runner watch did not start — ${couldNotStart(e)}. It runs '
        "through the Dart SDK: put `dart` (or Flutter's bin/) on PATH.",
      );
    }

    final reaper = await _startReaper(childPid: proc.pid);
    final signals = _watchSignals(proc);

    try {
      return await proc.exitCode;
    } finally {
      for (final sub in signals) {
        unawaited(sub.cancel());
      }
      // The watch ended on its own terms; the reaper has nothing left to guard
      // and would otherwise poll until this process exits.
      reaper?.kill();
    }
  }

  /// Subscriptions that bring [proc] down when this process is asked to stop.
  ///
  /// **`SIGINT` is watched but not forwarded.** In a terminal the tty delivers
  /// Ctrl-C to the whole foreground process group, so the child already got it
  /// and is draining; build_runner treats a *second* `SIGINT` as a hard
  /// `exit(2)`, so forwarding would convert today's graceful Ctrl-C into an
  /// abrupt one. The handler exists only to keep this process alive long enough
  /// to await the child's exit instead of dying first and orphaning it.
  ///
  /// `SIGTERM` and `SIGHUP` are the opposite case: the child hears neither
  /// (build_runner installs a handler for `SIGINT` alone), so they are
  /// translated into the one signal it does handle.
  ///
  /// **The second Ctrl-C is an escape hatch, not a courtesy.** Swallowing
  /// `SIGINT` for the whole life of the run replaces the default disposition,
  /// so a watch that wedges — lock contention, a builder that never returns —
  /// makes `frx` unkillable from the keyboard: the child never exits,
  /// `await proc.exitCode` never completes, and every Ctrl-C is absorbed. The
  /// old unsupervised path at least let the first one through. Counting them
  /// keeps the graceful first press and restores the way out.
  ///
  /// The way out kills the watch rather than leaving it to the reaper: the
  /// reaper sends one `SIGINT`, which a wedged watch — the case the hatch is
  /// for — ignores, and it would outlive this process as the orphan the
  /// module exists to prevent.
  ///
  /// What each signal *means* is [SignalPolicy]'s; this only connects it to
  /// the process's real signals.
  static List<StreamSubscription<ProcessSignal>> _watchSignals(Process proc) {
    final policy = SignalPolicy(
      stop: ({required interrupt}) => _stop(proc, interrupt: interrupt),
      giveUp: () {
        console.err.writeln('\n⚠ build_runner is not stopping — killing it.');
        _kill(proc);
        exit(130); // 128 + SIGINT, what a shell reports for an interrupted job
      },
      // The condition [signalPlan] signals the group on.
      echoes: _processGroupOf(proc.pid) == pid,
    );
    final subs = [
      ProcessSignal.sigint.watch().listen((_) => policy.interrupt()),
    ];

    void translate(ProcessSignal signal) {
      // `sigterm` cannot be watched on Windows; asking would throw.
      if (Platform.isWindows && signal != ProcessSignal.sigint) {
        return;
      }
      subs.add(signal.watch().listen((_) => unawaited(policy.terminate())));
    }

    translate(ProcessSignal.sigterm);
    translate(ProcessSignal.sighup);
    return subs;
  }

  /// Asks [proc] to drain, then insists.
  ///
  /// **Never to [Process.pid] alone.** `dart run` is a launcher: it compiles
  /// the build script and runs it as a *child* (`dartaotruntime`), and that
  /// child is what installs build_runner's `SIGINT` handler. Measured: two
  /// `SIGINT`s to the launcher left both processes running, and one to the
  /// group ended both. It is also why Ctrl-C works today, since a tty signals
  /// the whole foreground group rather than one pid. [signalPlan] decides which
  /// of the two shapes reaches the pair safely.
  ///
  /// [interrupt] off skips the ask: the watch already has its `SIGINT`, and
  /// a second is build_runner's hard exit.
  static Future<void> _stop(Process proc, {required bool interrupt}) async {
    if (interrupt) {
      _signalTree(proc.pid, ProcessSignal.sigint);
    }
    try {
      await proc.exitCode.timeout(drainTimeout);
    } on TimeoutException {
      _kill(proc);
    }
  }

  /// `KILL` to the whole watch, children first.
  ///
  /// With neither `pkill` nor `kill` to start, the launcher is killed from
  /// here: `KILL` needs no helper, and without it a minimal image had a stop
  /// whose bound was only a promise. That leaves the build script behind —
  /// what the helpers are for — but `frx` ends instead of waiting on a child
  /// nothing could reach.
  static void _kill(Process proc) {
    if (!_signalTree(proc.pid, ProcessSignal.sigkill)) {
      proc.kill(ProcessSignal.sigkill);
    }
  }

  /// How to reach the whole watch — the launcher *and* the build script under
  /// it — given who leads the child's process group.
  ///
  /// Prefers the group, which is the watch and nothing else *when we lead it*.
  /// Started from an interactive shell, job control makes `frx` a group leader,
  /// so its group holds exactly the launcher and the script. Started without
  /// job control (`nohup`, CI, a spawn from an editor), `frx` inherits the
  /// caller's group, and signalling that would reach the caller's other jobs —
  /// so there the child and its direct children are named by pid instead.
  ///
  /// Pure, and separated for that reason: which of the two it picks is the
  /// whole correctness question, and it is not observable from the outside of a
  /// process that has already exited.
  ///
  /// **The group form is only ever used for `INT`.** We are a member of that
  /// group, and `kill -KILL -<us>` would take us down with the watch: `run()`'s
  /// `finally` would never cancel the handlers or stop the reaper, the child's
  /// exit code would never be returned, and the shell would report `Killed: 9`
  /// for what the user asked to be a clean stop. `INT` is safe there because we
  /// hold a handler for it; `KILL` cannot be handled by anyone.
  ///
  /// **Children are signalled before the launcher.** `pkill -P <launcher>`
  /// finds children *of a living process* — kill the launcher first and the
  /// build script is already reparented to init, so the second command matches
  /// nothing and the escalation leaves behind exactly the orphan this module
  /// exists to prevent.
  static List<List<String>> signalPlan({
    required int selfPid,
    required int childPid,
    required int? childGroup,
    required String signal,
  }) {
    if (signal != 'KILL' && childGroup == selfPid) {
      return [
        ['kill', '-$signal', '-$selfPid'],
      ];
    }
    return [
      ['pkill', '-$signal', '-P', '$childPid'],
      ['kill', '-$signal', '$childPid'],
    ];
  }

  /// [signalPlan] as one shell line, for the reaper — which is a `bash -c` and
  /// cannot call back into Dart. Errors are swallowed because by the time it
  /// runs the watch may already be gone, and a reaper that prints to a terminal
  /// nobody owns any more is noise.
  static String reaperAim({
    required int selfPid,
    required int childPid,
    required int? childGroup,
  }) => signalPlan(
    selfPid: selfPid,
    childPid: childPid,
    childGroup: childGroup,
    signal: 'INT',
  ).map((c) => '${c.join(' ')} 2>/dev/null').join('; ');

  /// Carries out [signalPlan]; false when one of its commands could not be
  /// started at all.
  static bool _signalTree(int childPid, ProcessSignal signal) {
    final plan = signalPlan(
      selfPid: pid,
      childPid: childPid,
      childGroup: _processGroupOf(childPid),
      signal: signal == ProcessSignal.sigkill ? 'KILL' : 'INT',
    );
    var started = true;
    for (final command in plan) {
      try {
        Process.runSync(command.first, command.sublist(1));
      } on ProcessException {
        // `pkill` is absent from a minimal image, and `kill` can be a shell
        // builtin only. Reached from a signal listener through `unawaited`, so
        // an escape here is an unhandled async error rather than a message.
        started = false;
      }
    }
    return started;
  }

  /// The process group [target] belongs to, or null when `ps` cannot say.
  static int? _processGroupOf(int target) {
    try {
      final res = Process.runSync('ps', ['-o', 'pgid=', '-p', '$target']);
      return int.tryParse((res.stdout as String).trim());
    } on ProcessException {
      return null;
    }
  }

  /// The reaper's script on Windows, where there is no process group to
  /// signal and no `SIGINT` to send from outside.
  ///
  /// **The tree, not the pid.** [childPid] is the `dart` launcher (or the
  /// `cmd.exe` running a `dart.bat`), and the build script runs under it as a
  /// child: stopping the launcher alone leaves the script running with nobody
  /// above it — the orphan this module exists to prevent. `taskkill /T` walks
  /// the tree; `/F` because a console process cannot be asked to drain from
  /// outside its console.
  static String windowsReaper({required int selfPid, required int childPid}) =>
      'Wait-Process -Id $selfPid -ErrorAction SilentlyContinue; '
      'taskkill /PID $childPid /T /F';

  /// A detached process that outlives us and stops [childPid] once we are gone.
  ///
  /// The shape is build_runner's own — it starts exactly this one-liner for
  /// every child it spawns (`build_runner/lib/src/bootstrap/processes.dart`) —
  /// so it is a pattern already proven inside this dependency tree rather than
  /// an invention. Two deliberate differences: it watches *our* pid, where
  /// build_runner watches its own (which is why build_runner's reaper does
  /// nothing about this problem); and it sends `SIGINT` where build_runner
  /// sends `-9`, because the thing being stopped here is a watch with a lock to
  /// release, not a build script.
  ///
  /// Known limits, none of them repairable at this layer: the poll is
  /// second-granular; a recycled pid would make the reaper either never fire or
  /// fire at a stranger; and `kill -0` reports failure on `EPERM` as well as on
  /// "no such process", so a hostile-enough environment could make it act while
  /// we are alive. That last one bit VS Code in the field; here the parent is
  /// this process and the same user, so it is close to unreachable.
  static Future<Process?> _startReaper({required int childPid}) async {
    try {
      if (Platform.isWindows) {
        return await Process.start('powershell', [
          '-NoProfile',
          '-Command',
          windowsReaper(selfPid: pid, childPid: childPid),
        ], mode: ProcessStartMode.detached);
      }
      return await Process.start('bash', [
        '-c',
        'while kill -0 $pid 2>/dev/null; do sleep 1; done; ${reaperAim(selfPid: pid, childPid: childPid, childGroup: _processGroupOf(childPid))}',
      ], mode: ProcessStartMode.detached);
    } on ProcessException {
      // No `bash` or no `powershell` on PATH. The watch still runs; it just
      // loses the one guard that covers a hard kill of this process.
      return null;
    }
  }
}

/// What the signals this process receives mean for the watch it supervises,
/// apart from `ProcessSignal.watch()` so that a test can deliver them.
///
/// Public for the reason [WatchSupervision.signalPlan] is: which signal is
/// counted, and how often a stop runs, is the correctness question, and it is
/// not observable from outside a process that has already exited.
final class SignalPolicy {
  SignalPolicy({required this.stop, required this.giveUp, this.echoes = true});

  /// Drains the watch, then insists.
  ///
  /// [interrupt] false when the watch already has its `SIGINT` — a Ctrl-C
  /// came first, and the tty sent it to the child too — so the stop only
  /// bounds the drain that one started.
  final Future<void> Function({required bool interrupt}) stop;

  /// Kills the watch outright and ends this process.
  final void Function() giveUp;

  /// Whether a stop's `SIGINT` reaches this process too: true when we lead
  /// the child's process group, which is when [stop] signals the group — and
  /// we are in it.
  final bool echoes;

  Future<void>? _stopping;
  var _stopped = false;
  var _echoPending = false;
  var _interrupts = 0;

  /// `SIGTERM` or `SIGHUP`: stop the watch — once, however often it is asked.
  ///
  /// A second stop would send the group a second `SIGINT`, which build_runner
  /// treats as a hard `exit(2)`: the graceful drain the first one started,
  /// thrown away by a supervisor that sent `SIGTERM` twice. A Ctrl-C before
  /// it is the same case — the child heard that one — so the stop that
  /// follows sends nothing and only waits out the drain.
  ///
  /// Outside a terminal a Ctrl-C reaches this process alone, and then the
  /// watch drains for nobody until [WatchSupervision.drainTimeout] and the
  /// `KILL`. Which of the two happened cannot be told from here, and the
  /// wrong guess the other way is build_runner's hard exit mid-drain.
  Future<void> terminate() => _stopping ??= () {
    final interrupt = _interrupts == 0;
    _echoPending = interrupt && echoes;
    return stop(interrupt: interrupt).whenComplete(() => _stopped = true);
  }();

  /// `SIGINT`: the first lets the watch drain, the second gives up on it —
  /// whether or not a stop is under way.
  ///
  /// **A stop's own `SIGINT` is not a press.** When [echoes], [stop] has
  /// interrupted a group we belong to, and the next `SIGINT` is ours; counted,
  /// it would make one `SIGTERM` and one real Ctrl-C — or two `SIGTERM`s —
  /// reach [giveUp]. The signal is an event, so it is handled after
  /// [terminate] has returned and always finds the echo expected.
  ///
  /// **Nor is a stop a reason to stop counting.** Its bound —
  /// [WatchSupervision.drainTimeout], then `KILL` — holds only as far as a
  /// signal can be delivered, and on an image with no `kill` to start neither
  /// is: a policy that ignored every Ctrl-C once a stop began left frx
  /// unkillable from the keyboard. And once the stop has run its course with
  /// this process still here, the watch outlived its `KILL` and there is
  /// nothing left to wait for, so the next Ctrl-C gives up at once.
  void interrupt() {
    if (_echoPending && !_stopped) {
      _echoPending = false;
      return;
    }
    if (_stopped || ++_interrupts >= 2) {
      giveUp();
    }
  }
}
