import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/temp_tree.dart';

/// `flow` and `graph` refuse the way every other command does: `✗ <message>`
/// on stderr and 70, from the runner.
///
/// Reading rather than writing is no reason for a second voice. With a prefix
/// of their own, one command answered in both — a refusal raised under the
/// reader reached the runner, one the command raised itself did not — and
/// whoever reads stderr could not tell which rule a line followed.
void main() {
  final fx = useFixture();

  Future<void> refuses(List<String> args, String message) async {
    final r = await runInProcess(fx, args);
    expect(r.exitCode, 70, reason: args.join(' '));
    expect(r.stderr, startsWith('✗ '), reason: args.join(' '));
    expect(r.stderr, contains(message), reason: args.join(' '));
    expect(r.stdout, isEmpty, reason: args.join(' '));
  }

  group('flow', () {
    test(
      'outside a project',
      () => refuses([
        'flow',
        '--routes',
        '--root',
        TempTree('frx_no_project_').root.path,
      ], 'Could not find the monorepo root'),
    );

    test('a missing page is a usage error even outside a project', () async {
      // The arguments are checked before the project is looked for, as every
      // other command checks them: what was typed wrong is the first thing to
      // say, wherever it was typed.
      final nowhere = TempTree('frx_no_project_').root.path;
      for (final args in [
        ['flow', '--root', nowhere],
        ['flow', '--doc', '--root', nowhere],
        ['flow', '2fa', '--root', nowhere],
      ]) {
        final r = await runInProcess(fx, args);
        expect(r.exitCode, 64, reason: args.join(' '));
        expect(r.stderr, isNot(contains('monorepo root')), reason: '$args');
      }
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
    test(
      'outside a project',
      () => refuses([
        'graph',
        '--root',
        TempTree('frx_no_project_').root.path,
      ], 'Could not find the monorepo root'),
    );

    test('a focus that names nothing', () async {
      await refuses(['graph', '--focus', 'nope'], 'nothing in the graph');
    });

    test('a focus on a field the slice does not have', () async {
      await refuses(['graph', '--focus', 'logIn.valeu'], 'no field `valeu`');
    });
  });
}
