import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/util/exit_codes.dart';

import 'support/fixture.dart';

/// `frx … | head`: a reader that has seen enough closes the pipe, and the
/// command goes on to its end.
///
/// A process each, since the pipe is what is under test.
void main() {
  final read = useFixture();
  final unread = useFixture();

  /// Runs frx in [fixture] with nobody reading what it says.
  Future<({int exitCode, String stderr})> runUnread(
    Fixture fixture,
    List<String> args, {
    bool stderrToo = false,
  }) async {
    final process = await Process.start('dart', [
      await frxSnapshot(),
      ...args,
      '--root',
      fixture.root.path,
    ]);
    // Closes this end, long before the CLI is up and writes its first line.
    await process.stdout.listen((_) {}).cancel();
    var said = '';
    if (stderrToo) {
      await process.stderr.listen((_) {}).cancel();
    } else {
      said = await process.stderr.transform(utf8.decoder).join();
    }
    return (exitCode: await process.exitCode, stderr: said);
  }

  /// Every file of [fixture] by its path, to hold two trees against each other.
  Map<String, String> tree(Fixture fixture) => {
    for (final f in fixture.root.listSync(recursive: true).whereType<File>())
      p.relative(f.path, from: fixture.root.path): f.readAsStringSync(),
  };

  test('a writing command does all of its work', () async {
    // The files were written and the rest was not: no `dart format`, and the
    // docs left without the page.
    for (final fx in [read, unread]) {
      final docs = await runFrx(fx, ['flow', '--md']);
      expect(docs.exitCode, 0, reason: '${docs.stderr}');
    }
    final whole = await runFrx(read, ['add-page', 'archive']);
    final cut = await runUnread(unread, ['add-page', 'archive']);

    expect(whole.exitCode, 0, reason: '${whole.stderr}');
    expect(cut.exitCode, 0, reason: cut.stderr);
    expect(cut.stderr, isNot(contains('Unhandled exception')));
    expect(tree(unread), tree(read));
  });

  test('a refusal and a finding keep their exit codes', () async {
    unread.put('business/lib/redux/log_in/models/log_in_state.dart', '');
    final found = await runFrx(unread, ['doctor']);
    expect(found.exitCode, exitFound);
    expect((await runUnread(unread, ['doctor'])).exitCode, exitFound);
    expect(
      (await runUnread(unread, ['doctor'], stderrToo: true)).exitCode,
      exitFound,
    );
    expect(
      (await runUnread(unread, ['add-page'], stderrToo: true)).exitCode,
      exitUsage,
    );
  });

  test(
    'output that could not be written is said, not passed over',
    () async {
      // A reader that left wanted no more. A full disk is a truncated file
      // where `> graph.json` promised a whole one.
      final full = await Process.run('sh', [
        '-c',
        r'dart "$0" graph --json --root "$1" > /dev/full',
        await frxSnapshot(),
        read.root.path,
      ], stderrEncoding: utf8);
      expect(full.exitCode, exitFailure);
      expect(full.stderr, startsWith('✗ The output could not be written: '));
    },
    skip: File('/dev/full').existsSync() ? false : 'needs /dev/full',
  );
}
