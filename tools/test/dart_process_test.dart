import 'package:test/test.dart';
import 'package:tools/src/engine/dart_process.dart';

/// Which `dart` frx starts, described machine by machine.
///
/// The resolver takes its facts as arguments, so a Windows machine can be
/// described from any host — and the Windows cases are the ones that matter:
/// a Flutter-only install puts `dart.bat` on `PATH`, and `CreateProcess`
/// cannot start a batch file, so the bare name threw there after every write.
void main() {
  DartTool find(String path, Set<String> files) => DartTool.find(
    windows: true,
    pathVar: path,
    isFile: files.contains,
  );

  test('off Windows, the bare name, directly and without a line limit', () {
    final tool = DartTool.find(
      windows: false,
      pathVar: '/usr/bin:/opt/flutter/bin',
      isFile: (_) => false,
    );
    expect(tool.executable, 'dart');
    expect(tool.viaShell, isFalse);
    expect(tool.lineLimit, isNull);
  });

  group('on Windows', () {
    test('a dart.exe anywhere on PATH wins over an earlier shim', () {
      final tool = find(r'C:\flutter\bin;C:\dart-sdk\bin', {
        r'C:\flutter\bin\dart.bat',
        r'C:\dart-sdk\bin\dart.exe',
      });
      expect(tool.executable, r'C:\dart-sdk\bin\dart.exe');
      expect(tool.viaShell, isFalse);
    });

    test("beside Flutter's dart.bat, the SDK it caches is started", () {
      final tool = find(r'C:\Windows;C:\src\flutter\bin', {
        r'C:\src\flutter\bin\dart.bat',
        r'C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe',
      });
      expect(
        tool.executable,
        r'C:\src\flutter\bin\cache\dart-sdk\bin\dart.exe',
      );
      expect(tool.viaShell, isFalse);
    });

    test('a shim with no SDK cached yet runs through the shell', () {
      // Before Flutter's first run, which is what fetches the SDK — the batch
      // file does that itself, so it is the one thing that can run.
      final tool = find(r'C:\src\flutter\bin', {
        r'C:\src\flutter\bin\dart.cmd',
      });
      expect(tool.viaShell, isTrue);
      expect(
        tool.executable,
        'dart',
        reason: 'cmd /c strips the quotes off a quoted path with a space',
      );
      expect(tool.lineLimit, lessThan(8191));
    });

    test('nothing found leaves the bare name, started directly', () {
      // So the failure is a ProcessException the callers word, not cmd.exe's
      // "not recognized" and exit 9009 passed off as a failed format.
      final tool = find(r'C:\Windows;;C:\tools', {});
      expect(tool.executable, 'dart');
      expect(tool.viaShell, isFalse);
    });

    test('a direct start is still bounded by CreateProcess', () {
      final tool = find(r'C:\dart-sdk\bin', {r'C:\dart-sdk\bin\dart.exe'});
      expect(tool.lineLimit, 32767);
    });
  });

  group('through the shell', () {
    // `cmd.exe` reads the line for `/c` and again when `dart.bat` passes its
    // `%*` on. A project at `C:\dev\R&D` formatted `C:\dev\R` and then ran a
    // command named `D\…`.
    const shell = DartTool('dart', viaShell: true);

    test('a metacharacter is caret-escaped once for each reading', () {
      expect(shell.launchArguments(['format', r'C:\dev\R&D\a.dart']), [
        'format',
        r'C:\dev\R^^^&D\a.dart',
      ]);
      for (final meta in ['&', '|', '<', '>', '^', '%', '!']) {
        expect(
          shell.launchArguments(['a${meta}b']),
          ['a^^^${meta}b'],
          reason: '"$meta" means something to cmd.exe',
        );
      }
    });

    test('an argument dart:io quotes is left to its quotes', () {
      // Quoted, `&` is literal at both readings — and so would a caret be.
      const spaced = r'C:\My Projects\R&D\a.dart';
      expect(shell.launchArguments([spaced]), [spaced]);
    });

    test('a direct start hands its arguments over as they are', () {
      const direct = DartTool(r'C:\dart-sdk\bin\dart.exe');
      expect(direct.launchArguments([r'C:\dev\R&D\a.dart']), [
        r'C:\dev\R&D\a.dart',
      ]);
    });

    test('a run is measured by what the shell is handed', () {
      final files = [for (var i = 0; i < 40; i++) 'R&D&$i.dart'];
      const tool = DartTool('dart', viaShell: true, lineLimit: 200);
      for (final run in tool.batches(['format'], files)) {
        final line = [
          'dart',
          'format',
          ...tool.launchArguments(run),
        ].map((a) => '"$a"').join(' ');
        expect(line.length, lessThanOrEqualTo(200));
      }
    });
  });

  group('batches', () {
    final files = [
      for (var i = 0; i < 400; i++)
        'C:\\Users\\someone\\projects\\shop\\business\\lib\\redux\\f$i.dart',
    ];

    test('unbounded, everything is one run', () {
      expect(const DartTool('dart').batches(['format'], files), [files]);
    });

    test('nothing to run is no run at all', () {
      expect(
        const DartTool('dart', lineLimit: 100).batches(['format'], []),
        <List<String>>[],
      );
      expect(const DartTool('dart').batches(['format'], []), <List<String>>[]);
    });

    test('bounded, every run fits and every item appears once, in order', () {
      const tool = DartTool('dart', viaShell: true, lineLimit: 7679);
      final runs = tool.batches(['format'], files);

      expect(runs.length, greaterThan(1));
      expect(runs.expand((r) => r).toList(), files);
      for (final run in runs) {
        // What cmd.exe would be handed, every argument quoted.
        final line = ['dart', 'format', ...run].map((a) => '"$a"').join(' ');
        expect(line.length, lessThanOrEqualTo(7679));
      }
    });

    test('an item too long for any line still runs, alone', () {
      final long = 'x' * 200;
      final runs = const DartTool('dart', lineLimit: 100).batches(
        ['format'],
        [
          'a.dart',
          long,
          'b.dart',
        ],
      );
      expect(runs, [
        ['a.dart'],
        [long],
        ['b.dart'],
      ]);
    });
  });
}
