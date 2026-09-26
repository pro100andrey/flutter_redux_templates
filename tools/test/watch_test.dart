import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `frx watch --print` resolves the build_runner incantation without running
/// it.
void main() {
  final fx = useFixture();

  test('defaults to the whole workspace from the repo root', () async {
    final res = await runInProcess(fx, ['watch', '--print']);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('dart run build_runner watch --workspace'));
  });

  test('--package narrows to one package (no --workspace)', () async {
    final res = await runInProcess(fx, [
      'watch',
      '--package',
      'business',
      '--print',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('business'));
    expect(res.stdout, isNot(contains('--workspace')));
    expect(res.stdout, contains('build_runner watch'));
  });

  test('no flag build_runner has retired is passed', () async {
    // `--delete-conflicting-outputs` was carried here — and printed in every
    // "run this yourself" hint — long after build_runner dropped it. It never
    // failed a build: 2.15 answers
    // `W These options have been removed and were ignored`, so the only symptom
    // was a warning line and a copy-pasteable command that earned one. The
    // template floors build_runner at ^2.15.1, so there is no reachable version
    // where it means anything.
    final res = await runInProcess(fx, ['watch', '--print']);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, isNot(contains('--delete-conflicting-outputs')));
  });

  test('an unknown --package is a clean error', () async {
    final res = await runInProcess(fx, [
      'watch',
      '--package',
      'nope',
      '--print',
    ]);
    expect(res.exitCode, 70);
    expect(res.stderr, contains('nope'));
  });
}
