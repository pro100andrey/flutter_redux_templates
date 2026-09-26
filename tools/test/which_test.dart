import 'dart:convert';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `frx which` resolves an identifier back to its artifact — the authoritative
/// token → artifact map the editor rename relies on.
void main() {
  final fx = useFixture();

  Future<Map<String, dynamic>> which(String token, {int exitCode = 0}) async {
    final res = await runInProcess(fx, ['which', token, '--json']);
    expect(res.exitCode, exitCode, reason: res.stderr);
    return jsonDecode(res.stdout) as Map<String, dynamic>;
  }

  test(
    'a state class resolves to its substate with the State suffix',
    () async {
      expect(await which('LogInState'), {
        'kind': 'substate',
        'name': 'log_in',
        'suffix': 'State',
        'prefix': null,
      });
    },
  );

  test(
    'a Select<Pascal> resolves to its substate with the Select prefix',
    () async {
      expect(await which('SelectConnectivity'), {
        'kind': 'substate',
        'name': 'connectivity',
        'suffix': null,
        'prefix': 'Select',
      });
    },
  );

  test('a bare field resolves to its substate (no suffix/prefix)', () async {
    expect(await which('logIn'), {
      'kind': 'substate',
      'name': 'log_in',
      'suffix': null,
      'prefix': null,
    });
  });

  test('a route class resolves to its page with the Route suffix', () async {
    expect(await which('HomeRoute'), {
      'kind': 'page',
      'name': 'home',
      'suffix': 'Route',
      'prefix': null,
    });
  });

  test(
    'a connector class resolves to its page with the PageConnector suffix',
    () async {
      expect(await which('LogInPageConnector'), {
        'kind': 'page',
        'name': 'log_in',
        'suffix': 'PageConnector',
        'prefix': null,
      });
    },
  );

  test('an unknown identifier resolves to kind null, and exits 1', () async {
    // The JSON is still printed — the editor reads `kind: null` as "not
    // renamable" — but the code says no, so a script or an agent that gates
    // on it is not told yes. It was 0, and `frx which Nope && frx rename Nope`
    // went straight on to the rename.
    expect(await which('TotallyUnknownThing', exitCode: 1), {'kind': null});
  });

  test('a miss in the human mode exits 1 with the sentence', () async {
    final res = await runInProcess(fx, ['which', 'TotallyUnknownThing']);
    expect(res.exitCode, 1);
    expect(res.stdout, contains('is not a wired frx substate or page'));
  });

  test('a hit exits 0 in the human mode', () async {
    final res = await runInProcess(fx, ['which', 'HomeRoute']);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('page  home'));
  });

  test('a page whose name has a one-letter word resolves from its route, '
      'and the audit finds its connector', () async {
    // `x_axis` is written `XAxisRoute`; read back as `xaxis`, the audit looked
    // for xaxis_page_connector.dart and reported the page as unwired.
    final add = await runInProcess(fx, ['add-page', 'x_axis', '--no-format']);
    expect(add.exitCode, 0, reason: add.stderr);

    expect(await which('XAxisRoute'), {
      'kind': 'page',
      'name': 'x_axis',
      'suffix': 'Route',
      'prefix': null,
    });
    // The fixture has no generated parts, so the audit is not clean; what
    // matters is that it says nothing about this route.
    final doctor = await runInProcess(fx, ['doctor']);
    expect(doctor.stdout, isNot(contains('XAxisRoute')));
    expect(doctor.stdout, isNot(contains('xaxis')));
  });
}
