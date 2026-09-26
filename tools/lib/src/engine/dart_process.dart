/// Starting the Dart toolchain: which file `dart` is, how it is launched, and
/// how long one command line may be.
///
/// Every spawn of `dart` goes through here — `dart format` after a write,
/// build_runner, the supervised watch, `dart fix` after a rename — so each rule
/// is stated once. They are the editor extension's rules (`vscode/src/proc.ts`,
/// `findDart`), which met the same Windows machines first.
///
/// What a start that *fails* becomes is left to the caller, because it differs:
/// a format that cannot run is a warning over files already written, a build
/// that cannot run is a failed build reported with the write it follows, and a
/// watch that cannot start is a refusal. Each catches the [ProcessException]
/// that [runDart] and [startDart] let through, and words it with
/// [couldNotStart].
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

/// How `dart` is started on this machine.
final class DartTool {
  const DartTool(this.executable, {this.viaShell = false, this.lineLimit});

  /// Resolves `dart` from [pathVar], the raw `PATH`, asking [isFile] whether a
  /// candidate exists — the facts arrive as arguments so a test can describe a
  /// Windows machine from anywhere.
  ///
  /// **Off Windows, the bare name.** `execvp` searches `PATH` for it, and a
  /// `dart` that is a symlink into a Flutter checkout is an executable like any
  /// other.
  ///
  /// **On Windows, a file, found here.** `CreateProcess` tries `.exe` and
  /// nothing else, and a Flutter-only install puts `flutter\bin\dart.bat` on
  /// `PATH`, not an `.exe` — so the bare name cannot be started on exactly the
  /// machines this template is for. So `dart.exe` on `PATH` first (a
  /// standalone SDK);
  /// then, beside a `dart.bat`, the SDK Flutter keeps under `cache\dart-sdk`,
  /// which is what that batch file ends up running; and last the batch file
  /// itself, through `cmd.exe` — reached only before Flutter has fetched its
  /// SDK, which the batch file does on its first run.
  ///
  /// The shell is handed the bare name rather than the batch file's path:
  /// `cmd.exe /c` strips the outer quotes from a line holding more than two,
  /// so a quoted path with a space followed by a quoted argument would reach
  /// it broken, and the bare name resolves as it would at the user's prompt.
  ///
  /// Nothing found at all leaves the bare name, started directly, so the
  /// failure is the [ProcessException] every caller already handles.
  factory DartTool.find({
    required bool windows,
    required String? pathVar,
    required bool Function(String path) isFile,
  }) {
    if (!windows) {
      return const DartTool('dart');
    }

    final dirs = [
      for (final dir in (pathVar ?? '').split(';'))
        if (dir.isNotEmpty) dir,
    ];
    for (final dir in dirs) {
      final exe = p.windows.join(dir, 'dart.exe');
      if (isFile(exe)) {
        return DartTool(exe, lineLimit: _createProcessLimit);
      }
    }
    for (final dir in dirs) {
      for (final shim in const ['dart.bat', 'dart.cmd']) {
        if (!isFile(p.windows.join(dir, shim))) {
          continue;
        }
        final cached = p.windows.join(
          dir,
          'cache',
          'dart-sdk',
          'bin',
          'dart.exe',
        );
        return isFile(cached)
            ? DartTool(cached, lineLimit: _createProcessLimit)
            : const DartTool(
                'dart',
                viaShell: true,
                lineLimit: _cmdLimit - _shimAllowance,
              );
      }
    }
    return const DartTool('dart', lineLimit: _createProcessLimit);
  }

  /// What is started: a path, or a name for the OS (or the shell) to resolve.
  final String executable;

  /// Whether [executable] is started through the shell — only ever for a
  /// batch file on Windows, which nothing but `cmd.exe` runs.
  final bool viaShell;

  /// The longest command line this launch accepts, or null when nothing short
  /// enough to matter limits it.
  ///
  /// Only Windows sets one: `CreateProcess` stops at 32767 characters, and
  /// `cmd.exe` at 8191 — which a `dart format` over a freshly created project's
  /// every file, by absolute path, passes easily. Elsewhere the limit is the
  /// kernel's `ARG_MAX`, measured in megabytes, and one command stays one
  /// command.
  final int? lineLimit;

  static const _createProcessLimit = 32767;
  static const _cmdLimit = 8191;

  /// What a batch file puts in front of its `%*` when it re-runs the line —
  /// Flutter's names the cached SDK's `dart.exe` by absolute path — which
  /// counts against the same 8191.
  static const _shimAllowance = 512;

  /// [args] as this launch has to hand them over for `dart` to receive them
  /// unchanged.
  ///
  /// Only the shell needs anything done to them. `cmd.exe` reads the line
  /// twice — once for `/c`, and again when the batch file passes its `%*` on
  /// — and at each reading `& | < > ^ %`, and `!` under delayed expansion,
  /// mean something: a project at `C:\dev\R&D` formatted `C:\dev\R` and then
  /// ran a command named `D\…`. So each one is caret-escaped once per
  /// reading, as `vscode/src/proc.ts` does.
  ///
  /// Not in an argument `dart:io` quotes itself — one holding a space, a tab
  /// or a quote. Those quotes stay in place through both readings, so inside
  /// them the metacharacters are already literal, and so would a caret be.
  /// The one thing they do not protect is a `%NAME%` naming a set variable,
  /// and only writing the command line ourselves could, which `dart:io` does
  /// not allow.
  List<String> launchArguments(List<String> args) =>
      viaShell ? [for (final a in args) _launched(a)] : args;

  String _launched(String arg) => !viaShell || arg.contains(_quotedByDartIo)
      ? arg
      : arg.replaceAllMapped(_cmdMeta, (m) => '^^^${m[0]}');

  /// What makes `dart:io` wrap an argument in double quotes on Windows.
  static final _quotedByDartIo = RegExp('[ \t"]');

  /// `proc.ts`'s set, less the space and the quote an unquoted argument
  /// cannot hold.
  static final _cmdMeta = RegExp(r'[()\[\]%!^`<>&|;,*?]');

  /// [items] split into runs that each fit on one command line behind
  /// [leading] (`format`, say), in order and each item once; a single run
  /// when [lineLimit] is null.
  ///
  /// Counted pessimistically — every argument as if quoted, plus its
  /// separator, and as [launchArguments] hands it over — because a run that
  /// is one character too long fails whole. An item too long to share a line
  /// with anything still gets a run of its own; splitting it is not an
  /// option.
  List<List<String>> batches(List<String> leading, List<String> items) {
    final limit = lineLimit;
    if (limit == null || items.isEmpty) {
      return [if (items.isNotEmpty) items];
    }

    final base = [
      executable,
      ...launchArguments(leading),
    ].fold(0, (n, a) => n + _cost(a));
    final runs = <List<String>>[];
    var run = <String>[];
    var length = base;
    for (final item in items) {
      final cost = _cost(_launched(item));
      if (run.isNotEmpty && length + cost > limit) {
        runs.add(run);
        run = [];
        length = base;
      }
      run.add(item);
      length += cost;
    }
    runs.add(run);
    return runs;
  }

  static int _cost(String arg) => arg.length + 3;
}

const _key = #frxDartTool;

/// The launch for this machine, resolved once, on first use.
final _here = DartTool.find(
  windows: Platform.isWindows,
  pathVar: Platform.environment['PATH'],
  isFile: FileSystemEntity.isFileSync,
);

/// How `dart` is started in the current scope — this machine's unless a
/// [withDartTool] is in effect.
DartTool get dartTool => (Zone.current[_key] as DartTool?) ?? _here;

/// Runs [body] with every `dart` it starts launched as [tool].
///
/// The seam the tests use, held in a [Zone] for the reason the console is
/// (`util/console.dart`): scoped to the body that asked for it, so a test
/// that points `dart` at a stand-in cannot leak it into the next one.
R withDartTool<R>(DartTool tool, R Function() body) =>
    runZoned(body, zoneValues: {_key: tool});

/// `Process.run` of `dart <args>`, launched as [dartTool] says.
///
/// Throws [ProcessException] when `dart` cannot be started at all.
Future<ProcessResult> runDart(
  List<String> args, {
  String? workingDirectory,
}) {
  final tool = dartTool;
  return Process.run(
    tool.executable,
    tool.launchArguments(args),
    workingDirectory: workingDirectory,
    runInShell: tool.viaShell,
  );
}

/// `Process.start` of `dart <args>`, launched as [dartTool] says.
///
/// Throws [ProcessException] when `dart` cannot be started at all.
Future<Process> startDart(
  List<String> args, {
  String? workingDirectory,
  ProcessStartMode mode = ProcessStartMode.normal,
}) {
  final tool = dartTool;
  return Process.start(
    tool.executable,
    tool.launchArguments(args),
    workingDirectory: workingDirectory,
    mode: mode,
    runInShell: tool.viaShell,
  );
}

/// [e] as a clause for a sentence: which program, and the OS's reason.
String couldNotStart(ProcessException e) {
  final why = e.message.trim().isEmpty ? 'error ${e.errorCode}' : e.message;
  return 'could not start `${e.executable}` (${why.trim()})';
}
