import 'dart:convert';

import 'package:args/args.dart';
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/config/frx_config.dart';
import 'package:tools/src/util/console.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/temp_tree.dart';

void main() {
  group('FrxConfig.load', () {
    late TempTree dir;
    setUp(() => dir = TempTree('frx_cfg_'));

    test('reads the recognized keys', () {
      dir.put(
        '.frxrc',
        '{"buildRunner": true, "format": false, "substateKind": "table"}',
      );
      final c = FrxConfig.load(startDir: dir.root.path);
      expect(c.buildRunner, isTrue);
      expect(c.format, isFalse);
      expect(c.substateKind, 'table');
    });

    test('a missing file is an empty config', () {
      expect(FrxConfig.load(startDir: dir.root.path).isEmpty, isTrue);
    });

    test('a malformed file is ignored (empty), never throws', () {
      dir.put('.frxrc', '{ not json');
      expect(FrxConfig.load(startDir: dir.root.path).isEmpty, isTrue);
    });
  });

  group('FrxConfig.applyTo', () {
    // The real parsers, not a list of names: whether a default can be written
    // at all depends on the option — a flag with no `--no-` form cannot be
    // defaulted off.
    ArgParser parserOf(String command) =>
        FrxRunner().commands[command]!.argParser;
    final options = parserOf('add-substate').options;

    test('injects a flag the user did not set', () {
      const c = FrxConfig(buildRunner: true);
      expect(
        c.applyTo(['add-substate', 'x'], 'add-substate', options),
        contains('--build-runner'),
      );
    });

    test('an explicit flag always wins over the config', () {
      const c = FrxConfig(buildRunner: true);
      // User passed the short -b already: no duplicate injected.
      final out = c.applyTo(
        ['add-substate', 'x', '-b'],
        'add-substate',
        options,
      );
      expect(out.where((a) => a == '--build-runner'), isEmpty);
      // User passed --no-format: config's format:false must not add another.
      const c2 = FrxConfig(format: false);
      final out2 = c2.applyTo(
        ['add-substate', 'x', '--no-format'],
        'add-substate',
        options,
      );
      expect(out2.where((a) => a == '--no-format'), hasLength(1));
    });

    test('defaults go before `--`, and nothing after it counts as set', () {
      // After `--` every argument is a positional: a default appended there
      // would become a second name, and a name spelled `-b` is not the flag.
      const c = FrxConfig(buildRunner: true, substateKind: 'table');
      expect(
        c.applyTo(['add-substate', '--', '-b'], 'add-substate', options),
        ['add-substate', '--build-runner', '--kind', 'table', '--', '-b'],
      );
    });

    test('substateKind only defaults add-substate, not add-action', () {
      const c = FrxConfig(substateKind: 'table');
      expect(
        c.applyTo(['add-substate', 'x'], 'add-substate', options),
        containsAllInOrder(['--kind', 'table']),
      );
      // add-action also has a `kind` option, but with different values — leave
      // it.
      expect(
        c.applyTo(['add-action', 'x'], 'add-action', options),
        isNot(contains('--kind')),
      );
    });

    test('skips flags the command does not accept', () {
      const c = FrxConfig(buildRunner: true);
      // A command without build-runner (e.g. add-widget) gets nothing injected.
      expect(
        c.applyTo(
          ['add-widget', 'x'],
          'add-widget',
          parserOf('add-widget').options,
        ),
        isNot(contains('--build-runner')),
      );
    });

    test('a false default is written as the negation, and parses', () {
      const c = FrxConfig(buildRunner: false, format: false);
      final out = c.applyTo(['add-substate', 'x'], 'add-substate', options);
      expect(out, ['add-substate', 'x', '--no-build-runner', '--no-format']);
      expect(
        parserOf('add-substate').parse(out.sublist(1)).flag('build-runner'),
        isFalse,
      );
    });

    // `--build-runner` had no negation, so `"buildRunner": true` put a build
    // into every run — the editor's "never" and "Skip" included — with no
    // spelling on the command line that could take it back out.
    for (final command in ['add-substate', 'batch']) {
      test('an explicit choice beats the config both ways — $command', () {
        final parser = parserOf(command);
        bool chosen(FrxConfig c, String flag) => parser
            .parse(c.applyTo([command, 'x', flag], command, parser.options))
            .flag('build-runner');

        expect(
          chosen(const FrxConfig(buildRunner: true), '--no-build-runner'),
          isFalse,
        );
        expect(chosen(const FrxConfig(buildRunner: false), '-b'), isTrue);
        expect(
          chosen(const FrxConfig(buildRunner: false), '--build-runner'),
          isTrue,
        );
      });
    }
  });

  group('.frxrc end to end', () {
    final fx = useFixture();

    test('substateKind is applied, and an explicit --kind wins', () async {
      fx.file('.frxrc').writeAsStringSync('{"substateKind": "search"}');

      final def = await runInProcess(fx, ['add-substate', 'demo', '--dry-run']);
      expect(def.exitCode, 0, reason: def.stderr);
      expect(def.stdout, contains('kind: search'));

      final override = await runInProcess(fx, [
        'add-substate',
        'demo',
        '--kind',
        'value',
        '--dry-run',
      ]);
      expect(override.exitCode, 0, reason: override.stderr);
      expect(override.stdout, contains('kind: value'));
    });

    test('"buildRunner": false leaves a codegen command runnable', () async {
      fx.file('.frxrc').writeAsStringSync('{"buildRunner": false}');

      final r = await runInProcess(fx, ['add-substate', 'demo', '--dry-run']);
      expect(r.exitCode, 0, reason: r.stderr);
    });

    test('--no-build-runner takes back a build .frxrc turned on', () async {
      fx.file('.frxrc').writeAsStringSync('{"buildRunner": true}');

      final r = await runInProcess(fx, [
        'add-model',
        'money',
        '--no-build-runner',
        '--no-format',
        '--json',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      final build = (jsonDecode(r.stdout) as Map)['build'] as Map;
      expect(build['ran'], isFalse);
    });

    // `batch` and `new` hand the commands they build back to the runner. A
    // default applied only to the typed command line was one the project set
    // and a batch quietly ignored.
    test('the runner applies them however a command reaches it', () async {
      fx.file('.frxrc').writeAsStringSync('{"substateKind": "search"}');

      final captured = CapturedConsole();
      final code = await withConsole(
        captured,
        () => FrxRunner().run([
          'add-substate',
          'demo',
          '--dry-run',
          '--root',
          fx.root.path,
        ]),
      );
      expect(code, 0, reason: captured.errors);
      expect(captured.output, contains('kind: search'));
    });

    test('the project written into is the one whose .frxrc applies', () async {
      // args takes the last of two --root options, and batch appends its own
      // after an intent's. The lookup took the first, so a command wrote into
      // one project with another's defaults.
      final other = TempTree('frx_other_')
        ..put('.frxrc', '{"substateKind": "table"}');

      final r = await runInProcess(fx, [
        'add-substate',
        'demo',
        '--dry-run',
        '--root',
        other.root.path,
        '--root',
        fx.root.path,
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('kind: value'));
    });

    test('an intent in a batch gets them', () async {
      fx.file('.frxrc').writeAsStringSync('{"substateKind": "table"}');
      // Outside the fixture, which the batch writes into.
      final declaration = TempTree('frx_batch_').put(
        'batch.json',
        '{"intents": [{"command": "add-substate", "args": ["cart"]}]}',
      );

      final r = await runInProcess(fx, [
        'batch',
        declaration.path,
        '--dry-run',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        r.stdout,
        contains('retrieve_cart_action.dart'),
        reason: 'a table slice, as .frxrc asked',
      );
    });

    test('the wizard does not ask what .frxrc has already turned on', () async {
      // What the project has decided is not asked again.
      fx.file('.frxrc').writeAsStringSync('{"buildRunner": true}');

      // 1 substate, a name the fixture already has (so the command refuses
      // before any codegen), the first kind — and nothing after it.
      final r = await runInProcess(fx, ['new'], input: '1\nlog_in\n1\n');
      expect(r.stdout, isNot(contains('build_runner')));
      expect(r.stdout, isNot(contains('Aborted')));
      expect(r.stdout, contains('> frx add-substate log_in --root'));
    });
  });
}
