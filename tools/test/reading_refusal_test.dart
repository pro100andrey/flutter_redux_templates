import 'dart:io';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `flow` and `graph` refuse the way every other command does: `✗ <message>`
/// on stderr and 70, from the runner.
///
/// Reading rather than writing is no reason for a second voice. With a prefix
/// of their own, one command answered in both — a refusal raised under the
/// reader reached the runner, one the command raised itself did not — and
/// whoever reads stderr could not tell which rule a line followed.
void main() {
  late Fixture fx;

  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  Future<void> refuses(List<String> args, String message) async {
    final r = await runInProcess(fx, args);
    expect(r.exitCode, 70, reason: args.join(' '));
    expect(r.stderr, startsWith('✗ '), reason: args.join(' '));
    expect(r.stderr, contains(message), reason: args.join(' '));
    expect(r.stdout, isEmpty, reason: args.join(' '));
  }

  group('flow', () {
    test('outside a project', () {
      final empty = Directory.systemTemp.createTempSync('frx_no_project_');
      addTearDown(() => empty.deleteSync(recursive: true));
      return refuses([
        'flow',
        '--routes',
        '--root',
        empty.path,
      ], 'Could not find the monorepo root');
    });

    test('a page that is not there', () async {
      await refuses(['flow', 'nowhere'], 'no page "nowhere"');
      await refuses(['flow', 'nowhere', '--doc'], 'no page "nowhere"');
    });

    test('--check with no export to check', () async {
      await refuses(['flow', '--md', '--check'], 'does not exist');
    });

    test('--check --json still answers on stdout', () async {
      // A machine reader asked a question with an answer: there is no export.
      final r = await runInProcess(fx, ['flow', '--md', '--check', '--json']);
      expect(r.exitCode, 70);
      expect(r.stdout, contains('"enabled":false'));
    });
  });

  group('graph', () {
    test('outside a project', () {
      final empty = Directory.systemTemp.createTempSync('frx_no_project_');
      addTearDown(() => empty.deleteSync(recursive: true));
      return refuses([
        'graph',
        '--root',
        empty.path,
      ], 'Could not find the monorepo root');
    });

    test('a focus that names nothing', () async {
      await refuses(['graph', '--focus', 'nope'], 'nothing in the graph');
    });

    test('a focus on a field the slice does not have', () async {
      await refuses(['graph', '--focus', 'logIn.valeu'], 'no field `valeu`');
    });
  });
}
