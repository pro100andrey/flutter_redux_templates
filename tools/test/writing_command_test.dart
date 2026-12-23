import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/ast/source_index.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/commands/add_model_command.dart';
import 'package:tools/src/commands/writing_command.dart';
import 'package:tools/src/engine/apply.dart';
import 'package:tools/src/engine/build_step.dart';
import 'package:tools/src/engine/changeset.dart';
import 'package:tools/src/engine/transaction.dart';
import 'package:tools/src/engine/write_path.dart';
import 'package:tools/src/util/console.dart';
import 'package:tools/src/util/exit_codes.dart';
import 'package:tools/src/util/refusal.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// "A command that writes files" as a module rather than a convention.
///
/// Exercised through a command built on it, not in isolation: the thing worth
/// pinning is what a *command* gets for free — the flags it did not declare,
/// the tail it did not write, and the batch seam it does not know about.
void main() {
  late Fixture fx;
  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  /// Runs [command] through frx's own runner, so the exit codes and the `✗`
  /// rendering under test are the real ones — a bare [CommandRunner] has
  /// neither, and `refuse` would escape as an unhandled crash.
  Future<Ran> run(Command<int> command, List<String> args) async {
    final captured = CapturedConsole();
    final runner = FrxRunner()..addCommand(command);
    final code = await withConsole(
      captured,
      () => runner.runFrx([command.name, ...args, '--root', fx.root.path]),
    );
    return (exitCode: code, stdout: captured.output, stderr: captured.errors);
  }

  group('the flags a command does not declare', () {
    test('every writing command takes format, json and root', () {
      final parser = _Probe().argParser;
      expect(parser.options.keys, containsAll(['format', 'json', 'root']));
      // `--format` defaults on: a written file lands formatted unless asked
      // otherwise.
      expect(parser.options['format']!.defaultsTo, isTrue);
    });

    test('the optional ones are opt-in, and off by default', () {
      expect(_Probe().argParser.options.keys, isNot(contains('build-runner')));
      expect(_Probe().argParser.options.keys, isNot(contains('diff')));
      expect(_Codegen().argParser.options.keys, contains('build-runner'));
    });

    test('a command declaring a flag the base owns is a hard error', () {
      // `args` throws on a duplicate, which is the point: the invariant is
      // structural rather than checked by a test that walks the registry.
      expect(_Redeclares.new, throwsA(isA<ArgumentError>()));
    });
  });

  group('the tail a command does not write', () {
    test('writes the planned files and reports the count', () async {
      final res = await run(_Probe(), []);
      expect(res.exitCode, 0);
      expect(res.stdout, contains('Probe "thing"'));
      expect(res.stdout, contains('Wrote 1 file(s).'));
      expect(File(p.join(fx.root.path, 'probe.txt')).existsSync(), isTrue);
    });

    test('--dry-run writes nothing', () async {
      final res = await run(_Probe(), ['--dry-run']);
      expect(res.exitCode, 0);
      expect(File(p.join(fx.root.path, 'probe.txt')).existsSync(), isFalse);
    });

    test(
      'refuses to overwrite without --force, with the shared exit code',
      () async {
        File(p.join(fx.root.path, 'probe.txt')).writeAsStringSync('mine\n');
        final res = await run(_Probe(), []);
        // 70 is the contract the editor reads: `scaffold.ts` retries with
        // --force.
        expect(res.exitCode, 70);
        expect(res.stderr, contains('already exists'));
        expect(
          File(p.join(fx.root.path, 'probe.txt')).readAsStringSync(),
          'mine\n',
        );
      },
    );

    test('--force overwrites', () async {
      File(p.join(fx.root.path, 'probe.txt')).writeAsStringSync('mine\n');
      expect((await run(_Probe(), ['--force'])).exitCode, 0);
      expect(
        File(p.join(fx.root.path, 'probe.txt')).readAsStringSync(),
        contains('written by the probe'),
      );
    });

    test("a --force of the command's own is not an overwrite", () async {
      // `add-field --force` retypes a field and `remove --force` applies. The
      // collision guard read the flag by name and took both for "overwrite".
      File(p.join(fx.root.path, 'probe.txt')).writeAsStringSync('mine\n');
      final res = await run(_OwnForce(), ['--force']);
      expect(res.exitCode, 70);
      expect(res.stderr, contains('already exists'));
      expect(
        res.stderr,
        isNot(contains(kOverwriteHint)),
        reason: 'the only --force it takes is not the remedy',
      );
      expect(
        File(p.join(fx.root.path, 'probe.txt')).readAsStringSync(),
        'mine\n',
      );
    });

    test('a destructive command previews unless told to --apply', () async {
      final probe = File(p.join(fx.root.path, 'probe.txt'));
      final preview = await run(_Destructive(), []);
      expect(preview.exitCode, 0);
      expect(preview.stdout, contains('re-run with --apply'));
      expect(probe.existsSync(), isFalse);

      expect((await run(_Destructive(), ['--apply'])).exitCode, 0);
      expect(probe.existsSync(), isTrue);
    });

    test('its --force is the old --apply, and not an overwrite', () async {
      final probe = File(p.join(fx.root.path, 'probe.txt'))
        ..writeAsStringSync('mine\n');
      final res = await run(_Destructive(), ['--force']);
      expect(res.exitCode, 70, reason: 'applied, and refused at the guard');
      expect(res.stderr, isNot(contains(kOverwriteHint)));
      expect(probe.readAsStringSync(), 'mine\n');
    });

    test('--json emits the changeset and nothing else', () async {
      final res = await run(_Probe(), ['--json']);
      final json = jsonDecode(res.stdout) as Map<String, dynamic>;
      expect(json['command'], 'probe');
      expect(json['applied'], isTrue);
      expect(json['changes'], isA<List<dynamic>>());
      // The header and the file list are for a human; stdout has to stay
      // parseable.
      expect(res.stdout, isNot(contains('Probe "thing"')));
    });

    test("the command's own narration lands between plan and result", () async {
      final res = await run(_Probe(), []);
      expect(
        res.stdout.indexOf('the probe says so'),
        greaterThan(res.stdout.indexOf('Files:')),
      );
      expect(
        res.stdout.indexOf('the probe says so'),
        lessThan(res.stdout.indexOf('Wrote')),
      );
    });
  });

  group('the collision guard', () {
    File probe() => File(p.join(fx.root.path, 'probe.txt'));

    test('a target that is not UTF-8 is a collision, not a crash', () async {
      // The report read every overwrite target as text before the guard ran,
      // so a Latin-1 byte was an uncaught FileSystemException and exit 255.
      probe().writeAsBytesSync([0x2f, 0x2f, 0x20, 0xe9, 0x0a]);
      final res = await run(_Probe(), []);
      expect(res.exitCode, exitFailure, reason: res.stderr);
      expect(res.stderr, contains('probe.txt already exists.'));
      expect(res.stderr, contains(kOverwriteHint));
      expect(probe().readAsBytesSync(), [0x2f, 0x2f, 0x20, 0xe9, 0x0a]);
    });

    test('--force replaces it, and the result does not pretend to diff '
        'text it could not read', () async {
      probe().writeAsBytesSync([0xe9, 0x0a]);
      final res = await run(_Probe(), ['--force', '--json']);
      expect(res.exitCode, 0, reason: res.stderr);
      final change =
          ((jsonDecode(res.stdout) as Map)['changes'] as List).single as Map;
      expect(change['op'], 'overwrite');
      expect(change['diff'], contains('Binary files'));
      expect(probe().readAsStringSync(), 'written by the probe');
    });

    group('in a preview, as in the run it previews', () {
      // The guard ran only when writing, so a preview showed a plan the run
      // then refused — and a move onto a file already there showed as a plain
      // move, with nothing said about how to get past it.
      test('a blocked overwrite is marked, and refused the same way', () async {
        probe().writeAsStringSync('mine\n');
        final res = await run(_Probe(), ['--dry-run']);
        expect(res.exitCode, exitFailure);
        expect(res.stdout, contains('probe.txt  ✗ already exists'));
        expect(res.stdout, isNot(contains('nothing written')));
        expect(res.stderr, contains('probe.txt already exists.'));
        expect(res.stderr, contains(kOverwriteHint));
      });

      test('--force makes it a previewed overwrite', () async {
        probe().writeAsStringSync('mine\n');
        final res = await run(_Probe(), ['--dry-run', '--force']);
        expect(res.exitCode, 0, reason: res.stderr);
        expect(res.stdout, contains('overwrite'));
        expect(res.stdout, isNot(contains('✗')));
      });

      test('a machine preview refuses with nothing on stdout', () async {
        probe().writeAsStringSync('mine\n');
        final res = await run(_Probe(), ['--dry-run', '--json']);
        expect(res.exitCode, exitFailure);
        expect(res.stdout, isEmpty);
        expect(res.stderr, contains(kOverwriteHint));
      });

      test('a move onto a file already there names the remedy', () async {
        File(p.join(fx.root.path, 'from.txt')).writeAsStringSync('moved\n');
        File(p.join(fx.root.path, 'to.txt')).writeAsStringSync('mine\n');
        final preview = await run(_Mover(), []);
        final applied = await run(_Mover(), ['--apply']);

        for (final res in [preview, applied]) {
          expect(res.exitCode, exitFailure);
          expect(
            res.stderr,
            contains('to.txt already exists. Move it away or remove it first.'),
          );
          expect(res.stderr, isNot(contains('--force')), reason: 'not taken');
        }
        expect(
          preview.stdout,
          matches(
            RegExp(r'from\.txt → \S*to\.txt  ✗ destination already exists'),
          ),
        );
        expect(
          File(p.join(fx.root.path, 'to.txt')).readAsStringSync(),
          'mine\n',
        );
      });

      test('so does a move whose source is gone', () async {
        final res = await run(_Mover(), []);
        expect(res.exitCode, exitFailure);
        expect(res.stdout, contains('✗ source does not exist'));
        expect(res.stderr, contains('from.txt does not exist.'));
      });
    });
  });

  group('the plan, without applying it', () {
    // The payoff of handing a plan back rather than performing it: what a
    // command decided is readable without a process, a workspace teardown or a
    // captured stdout. Nothing here writes a file.
    test('says what it would change, and applies nothing', () async {
      final repo = FrxWorkspace(fx.root);
      final plan = await _Probe().planFor(repo, _noArgs);
      expect(plan.header, 'Probe "thing"');
      expect(
        plan.changes.changes.single,
        isA<WriteFile>().having((c) => p.basename(c.path), 'path', 'probe.txt'),
      );
      expect(File(p.join(fx.root.path, 'probe.txt')).existsSync(), isFalse);
    });

    test('a refusal is reachable without running the command', () {
      expect(
        () => _Refuses().planFor(FrxWorkspace(fx.root), _noArgs),
        throwsA(isA<FrxRefusal>()),
      );
    });

    test('is made against one snapshot of the sources', () async {
      // Outside a scope `sourceIndex` is a fresh index per lookup, so a plan
      // that asked twice parsed twice. Each command wrapped itself, or not.
      final probe = _Snapshots();
      expect((await run(probe, [])).exitCode, 0);
      expect(probe.oneIndex, isTrue);
    });

    test('a real command plans from the results it is handed', () async {
      // The name helpers read `argResults`, which only a runner sets, so no
      // real command's plan could be asked for this way.
      final command = AddModelCommand();
      final plan = await command.planFor(
        FrxWorkspace(fx.root),
        command.argParser.parse(['money']),
      );
      expect(plan.header, contains('Money'));
      expect(
        plan.changes.changes.map((c) => p.basename(c.path)),
        contains('money.dart'),
      );
    });

    test('and a usage error in them is one, runner or not', () {
      final command = AddModelCommand();
      expect(
        () => command.planFor(
          FrxWorkspace(fx.root),
          command.argParser.parse([]),
        ),
        throwsA(isA<UsageException>()),
      );
    });
  });

  group('the command line, before the workspace', () {
    test('a missing name is a usage error even outside a project', () async {
      // Locating the workspace came first, so the answer to a mistyped command
      // line was "no monorepo root" and exit 70 — about the directory rather
      // than the typing.
      final nowhere = Directory.systemTemp.createTempSync('frx_nowhere_');
      addTearDown(() => nowhere.deleteSync(recursive: true));
      final captured = CapturedConsole();
      final code = await withConsole(
        captured,
        () => FrxRunner().runFrx(['add-model', '--root', nowhere.path]),
      );
      expect(code, exitUsage, reason: captured.errors);
      expect(captured.errors, contains('<name>'));
    });
  });

  group('refusing', () {
    test('names what to fix, exits 70, and writes nothing', () async {
      final res = await run(_Refuses(), []);
      expect(res.exitCode, 70);
      expect(res.stderr, contains('✗ nothing doing here'));
      expect(res.stdout, isEmpty);
    });
  });

  group('after the write', () {
    // The steps once a write has landed were ordered twice — once in the
    // single-command tail, once in batch — and the two asked "am I inside a
    // transaction?" differently.
    test(
      'format, refresh, the after-steps, then the build, in one place',
      () async {
        final order = <String>[];
        final transaction = WriteTransaction()
          ..stage(
            Changeset([WriteFile(p.join(fx.root.path, 'gen.txt'), 'x\n')]),
          );
        final captured = CapturedConsole();
        await withConsole(
          captured,
          () => settle(
            transaction,
            format: false,
            refresh: ({required report}) => order.add('refresh'),
            afterApply: [() async => order.add('after')],
            beforeBuild: () => order.add('announce'),
            builds: [
              BuildStep.build(fx.root.path, nextHint: 'generate code'),
            ],
          ),
        );
        expect(order, ['refresh', 'after', 'announce']);
        expect(captured.output, contains('Next: generate code'));
      },
    );

    test('a command inside a transaction that cannot take its after-steps '
        'is an error, not an early run', () async {
      var ran = false;
      final plan = WritePlan(
        changes: Changeset([
          WriteFile(p.join(fx.root.path, 'probe.txt'), 'x\n'),
        ]),
        header: 'Probe',
        afterApply: () async => ran = true,
      );
      final transaction = WriteTransaction();
      await expectLater(
        withConsole(
          CapturedConsole(),
          () => withTransaction(
            transaction,
            () => runChangeset(
              plan,
              const WriteOptions(command: 'probe', format: false),
              repoRoot: fx.root,
            ),
          ),
        ),
        throwsStateError,
      );
      expect(ran, isFalse, reason: 'it ran before its owner had committed');
      transaction.rollback();
    });
  });

  group('inside a batch', () {
    test('the write stages into the enclosing transaction, undoably', () async {
      final transaction = BatchTransaction();
      final file = File(p.join(fx.root.path, 'probe.txt'));

      await withTransaction(transaction, () => run(_Probe(), []));
      expect(file.existsSync(), isTrue);
      expect(transaction.written, contains(file.path));
      // The per-intent report the batch merges into one.
      expect(transaction.reports, hasLength(1));

      // A batch fails or lands as one: intent five failing takes the first four
      // back with it.
      transaction.rollback();
      expect(file.existsSync(), isFalse);
    });

    test('the codegen step is handed over rather than run', () async {
      final transaction = BatchTransaction();
      await withTransaction(transaction, () => run(_Codegen(), []));
      // Codegen is outside the transaction and runs once after it, not once
      // per intent.
      expect(transaction.buildSteps, hasLength(1));
      transaction.rollback();
    });

    test(
      'the report goes to the transaction, for the batch to merge',
      () async {
        // Narration is silenced by the batch's own `withConsole`, not here;
        // what the base owes the transaction is the per-intent report it merges
        // into one.
        final transaction = BatchTransaction();
        await withTransaction(transaction, () => run(_Probe(), ['--json']));
        expect(transaction.reports, hasLength(1));
        transaction.rollback();
      },
    );
  });
}

/// Empty results, for the tests that read a plan rather than run a command.
final ArgResults _noArgs = ArgParser().parse(const []);

/// A command that writes one file, so the base's tail has something to carry.
class _Probe extends WritingCommand {
  @override
  String get name => 'probe';

  @override
  String get description => 'Writes a probe file.';

  @override
  List<String> get positionals => const [];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async =>
      WritePlan(
        changes: Changeset([
          WriteFile(
            p.join(repo.root.path, 'probe.txt'),
            'written by the probe',
          ),
        ]),
        header: 'Probe "thing"',
        narrate: () => console.out.writeln('  • the probe says so'),
      );
}

/// Opts into the codegen flag, and hands back a build step.
class _Codegen extends WritingCommand {
  @override
  String get name => 'codegen';

  @override
  String get description => 'Writes a file that needs generating.';

  @override
  List<String> get positionals => const [];

  @override
  WriteFlags get flags => const WriteFlags(buildRunner: true);

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    final target = p.join(repo.root.path, 'business', 'lib', 'gen.dart');
    return WritePlan(
      changes: Changeset([WriteFile(target, '// needs generating\n')]),
      header: 'Codegen "thing"',
      build: (written) => BuildStep.build(
        FrxWorkspace.packageRootOf(written.first),
        nextHint: 'generate code',
      ),
    );
  }
}

/// Writes the probe file, and takes a `--force` that means something else —
/// as `add-field`'s does.
class _OwnForce extends _Probe {
  @override
  String get name => 'own-force';

  @override
  WriteFlags get flags => const WriteFlags(force: false);

  @override
  void describeArgs(ArgParser parser) =>
      parser.addFlag('force', negatable: false, help: 'Not an overwrite.');
}

/// Writes the probe file only when told to `--apply`, as `remove` does.
class _Destructive extends _Probe {
  @override
  String get name => 'destructive';

  @override
  WriteFlags get flags => const WriteFlags.destructive(applies: 'the probe');
}

/// Moves `from.txt` to `to.txt` on `--apply`, as `rename` moves a page.
class _Mover extends WritingCommand {
  @override
  String get name => 'mover';

  @override
  String get description => 'Moves a file.';

  @override
  List<String> get positionals => const [];

  @override
  WriteFlags get flags => const WriteFlags.destructive(applies: 'the move');

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async =>
      WritePlan(
        changes: Changeset([
          MoveFile(
            from: p.join(repo.root.path, 'from.txt'),
            path: p.join(repo.root.path, 'to.txt'),
          ),
        ]),
        header: 'Move "thing"',
      );
}

/// Records whether its plan saw one source index throughout.
class _Snapshots extends _Probe {
  bool? oneIndex;

  @override
  String get name => 'snapshots';

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async {
    oneIndex = identical(sourceIndex, sourceIndex);
    return WritePlan(changes: Changeset(), header: 'Snapshots');
  }
}

/// Refuses, to pin the one way of saying so.
class _Refuses extends WritingCommand {
  @override
  String get name => 'refuses';

  @override
  String get description => 'Always refuses.';

  @override
  List<String> get positionals => const [];

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async =>
      refuse('nothing doing here');
}

/// Redeclares a flag the base already owns.
class _Redeclares extends WritingCommand {
  @override
  String get name => 'redeclares';

  @override
  String get description => 'Declares --root a second time.';

  @override
  void describeArgs(ArgParser parser) => parser.addOption('root');

  @override
  Future<WritePlan> planFor(FrxWorkspace repo, ArgResults results) async =>
      WritePlan(changes: Changeset(), header: 'never');
}
