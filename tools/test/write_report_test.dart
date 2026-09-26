import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/engine/changeset.dart';
import 'package:tools/src/engine/dart_process.dart';
import 'package:tools/src/engine/write_report.dart';
import 'package:tools/src/util/exit_codes.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/shape.dart';
import 'support/temp_tree.dart';

/// The machine write format: **one shape in two states**.
///
/// The properties worth pinning are the ones a consumer builds against and
/// cannot re-derive — that the planned and applied results are the same object
/// plus a marker, that a change carries a diff rather than file contents, and
/// that a build handed to a live watch is reported where it happened.
void main() {
  _renderingTests();

  late Fixture fx;

  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  Future<Map<String, Object?>> write(List<String> args) async {
    final r = await runInProcess(fx, args);
    expect(r.exitCode, 0, reason: '${args.join(' ')}\n${r.stderr}');
    return jsonDecode(r.stdout) as Map<String, Object?>;
  }

  List<Map<String, Object?>> changes(Map<String, Object?> out) =>
      (out['changes']! as List).cast<Map<String, Object?>>();

  group('one shape in two states', () {
    test('the plan and the result differ only by the applied marker', () async {
      // The claim atomicity buys: with no partial state to describe, the result
      // *is* the plan plus a flag, so there is no second format for results.
      final planned = await write([
        'add-page',
        'settings',
        '--dry-run',
        '--json',
      ]);
      final applied = await write(['add-page', 'settings', '--json']);

      expectSameShape(planned, applied);
    });

    test('no version field — the additive-only rule is the contract', () async {
      final out = await write(['add-substate', 'cart', '--dry-run', '--json']);
      expect(out.keys, isNot(contains('version')));
      expect(out.keys, isNot(contains('schemaVersion')));
    });

    test(
      'the dry run wrote nothing, which is what "not applied" means',
      () async {
        await write(['add-page', 'settings', '--dry-run', '--json']);
        expect(
          fx.file('ui/lib/pages/settings_page.dart').existsSync(),
          isFalse,
        );
      },
    );
  });

  group('a change carries its address, its operation and a diff', () {
    test(
      'a creation names the file it will make and diffs against nothing',
      () async {
        final out = await write([
          'add-page',
          'settings',
          '--dry-run',
          '--json',
        ]);
        final page = changes(out).firstWhere(
          (c) => (c['path']! as String).endsWith('settings_page.dart'),
        );
        expect(page['op'], 'create');
        expect(page['path'], fx.path('ui/lib/pages/settings_page.dart'));
        expect(page['diff'], contains('+++ b/ui/lib/pages/settings_page.dart'));
        expect(page['diff'], contains('+class SettingsPage'));
      },
    );

    test('an edit diffs against what the file still holds', () async {
      final out = await write(['add-page', 'settings', '--dry-run', '--json']);
      final router = changes(
        out,
      ).firstWhere((c) => (c['path']! as String).endsWith('app_router.dart'));
      expect(router['op'], 'edit');
      expect(
        router['diff'],
        contains('+++ b/app/lib/navigation/app_router.dart'),
      );
      expect(router['diff'], contains('+'));
    });

    test('no whole-file contents appear anywhere', () async {
      // A payload two source files large per file touched is what the diff
      // exists to avoid — so there is no `content`/`after` field to grow into.
      final out = await write(['add-page', 'settings', '--dry-run', '--json']);
      for (final c in changes(out)) {
        expect(c.keys, isNot(contains('content')));
        expect(c.keys, isNot(contains('after')));
        expect(c.keys, isNot(contains('before')));
      }
    });

    test('a move names both ends and carries no diff', () async {
      expect((await runInProcess(fx, ['add-substate', 'profile'])).exitCode, 0);
      final out = await write([
        'rename',
        'profile',
        'member',
        '--kind',
        'substate',
        '--json',
      ]);
      final move = changes(out).firstWhere((c) => c['op'] == 'move');
      expect(move['from'], contains('profile'));
      expect(move['path'], contains('member'));
      expect(
        move.keys,
        isNot(contains('diff')),
        reason: 'the operation and the two paths already say all of it',
      );
    });

    test('a removal names the folder and the file it drops', () async {
      expect((await runInProcess(fx, ['add-substate', 'cart'])).exitCode, 0);
      final out = await write(['remove', 'cart', '--apply', '--json']);
      final ops = changes(out).map((c) => c['op']).toSet();
      expect(ops, contains('delete-directory'));
      expect(ops, contains('edit'), reason: 'the unwiring edits come with it');
    });

    test(
      'an apply in a repo with docs/flows keeps stdout to the one object',
      () async {
        // The docs refresh runs after every apply and used to say so on stdout,
        // ahead of the changeset — which made every `--apply --json` in a repo
        // that had opted into docs/flows unparseable. What it says now goes to
        // stderr, where it is still said.
        Directory(
          p.join(fx.root.path, 'docs', 'flows'),
        ).createSync(recursive: true);
        expect((await runInProcess(fx, ['add-page', 'settings'])).exitCode, 0);
        final r = await runInProcess(fx, [
          'remove',
          'settings',
          '--apply',
          '--json',
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        expect(r.stdout.trim().split('\n'), hasLength(1), reason: r.stdout);
        expect(jsonDecode(r.stdout), isA<Map<String, Object?>>());
        expect(r.stderr, contains('docs/flows refreshed'));
      },
    );
  });

  group('the result reports the process facts of its own command', () {
    test(
      'the codegen step is named, and nothing ran without being asked',
      () async {
        final out = await write(['add-model', 'money', '--json']);
        final build = out['build'] as Map<String, Object?>?;
        expect(build, isNotNull, reason: 'add-model needs codegen');
        expect(build!['package'], contains('models'));
        expect(build['command'], contains('build_runner'));
        expect(build['ran'], isFalse, reason: 'no --build-runner was given');
      },
    );

    test('a build handed to a running watch is named in the result', () async {
      // The rule *machine output describes the file tree* deciding a case: an
      // agent needs the hand-off at the moment it acts, not when it audits
      // later. The watch is a decoy whose command line matches the scan and
      // whose parent (this test process) is alive, so it counts as live —
      // spawning a real one would take over the fixture.
      final script = File(
        p.join(Directory.systemTemp.path, 'build_runner_decoy.sh'),
      )..writeAsStringSync('sleep 30\n');
      // Started *inside the fixture*: a watch is only this build's partner
      // when it is watching this tree, and one running anywhere else is
      // another project's — which is what `frx batch -b` used to hand the
      // build to, reporting success and generating nothing.
      final decoy = await Process.start('sh', [
        script.path,
        'watch',
      ], workingDirectory: fx.root.path);
      addTearDown(() {
        decoy.kill(ProcessSignal.sigkill);
        if (script.existsSync()) {
          script.deleteSync();
        }
      });
      await Future<void>.delayed(const Duration(milliseconds: 400));

      final out = await write(['add-model', 'money', '--json']);
      final build = out['build']! as Map<String, Object?>;
      expect(build['handedToWatch'], isTrue);
      expect(build['ran'], isFalse);
      expect(build['watchPid'], isA<int>());
    }, testOn: 'posix');

    test(
      'a command with no codegen step reports no build',
      () async {
        // `add-selector` edits the facade and generates nothing.
        final out = await write([
          'add-selector',
          'log_in',
          'isReady',
          '--expr',
          '_state.logIn.email != null',
          '--json',
        ]);
        expect(out.keys, isNot(contains('build')));
      },
      skip: Platform.isWindows ? 'the decoy watch is spawned through sh' : null,
    );

    test('the command names itself, so a log of results is readable', () async {
      final out = await write(['add-substate', 'cart', '--dry-run', '--json']);
      expect(out['command'], 'add-substate');
    });
  });

  group('a build that fails after the write', () {
    // The changeset has landed by then. A build that threw took the report
    // with it: files written, empty stdout, exit 70 — and the editor said
    // "FRX failed" over a write that had happened.
    const missing = DartTool('/frx-nonexistent/dart');

    Future<Ran> build(List<String> args, {DartTool tool = missing}) =>
        withDartTool(
          tool,
          () => runInProcess(fx, [...args, '-b', '--no-format']),
        );

    Map<String, Object?> buildOf(Ran r) =>
        (jsonDecode(r.stdout) as Map<String, Object?>)['build']!
            as Map<String, Object?>;

    test('still prints the result, the build marked failed', () async {
      final r = await build(['add-substate', 'cart', '--json']);
      expect(r.exitCode, exitFailure, reason: 'dart could not start');
      final out = jsonDecode(r.stdout) as Map<String, Object?>;
      expect(out['applied'], isTrue);
      final built = buildOf(r);
      expect(built['ran'], isFalse);
      expect(built['failed'], isTrue);
      expect(built['error'], contains('/frx-nonexistent/dart'));
      expect(
        fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
        isTrue,
      );
    });

    test("keeps build_runner's own exit code when it ran", () async {
      final bin = TempTree('frx_failing_dart_');
      final dart = bin.put('dart', '#!/bin/sh\n[ "\$1" = run ] && exit 3\n');
      Process.runSync('chmod', ['+x', dart.path]);

      final r = await build([
        'add-substate',
        'cart',
        '--json',
      ], tool: DartTool(dart.path));
      expect(r.exitCode, 3);
      final built = buildOf(r);
      expect(built['ran'], isTrue);
      expect(built['failed'], isTrue);
      expect(built['error'], contains('exit 3'));
    }, testOn: 'posix');

    test(
      'the human report says the files landed and the build did not',
      () async {
        final r = await build(['add-substate', 'cart']);
        expect(r.exitCode, exitFailure);
        expect(r.stdout, contains('✓ Wrote'));
        expect(r.stderr, contains('✗ build_runner did not run'));
        expect(r.stderr, contains('The files are written'));
        expect(r.stderr, contains('build_runner build'));
      },
    );

    test(
      'a build that worked, or was never asked for, has not failed',
      () async {
        final planned = await write([
          'add-model',
          'money',
          '--dry-run',
          '--json',
        ]);
        final applied = await write(['add-model', 'money', '--json']);
        for (final out in [planned, applied]) {
          final built = out['build']! as Map<String, Object?>;
          expect(built['failed'], isFalse);
          expect(built.containsKey('error'), isTrue);
          expect(built['error'], isNull);
        }
        expectSameShape(planned, applied);
      },
    );

    test('a batch keeps its combined report', () async {
      final declaration = TempTree('frx_batch_').put(
        'batch.json',
        '{"intents": [{"command": "add-substate", "args": ["cart"]}]}',
      );
      final r = await build(['batch', declaration.path, '--json']);
      expect(r.exitCode, exitFailure);
      final out = jsonDecode(r.stdout) as Map<String, Object?>;
      expect(out['applied'], isTrue);
      expect(buildOf(r)['failed'], isTrue);
      expect(r.stderr, contains('The files are written'));
    });
  });

  group('what a command has to warn about travels with the result', () {
    // The editor runs every writing command with `--json`, which skips the
    // narration; a warning said only there reached nobody, and a public page
    // stayed behind the guard with a "created page" toast over it.
    void renameAuthArea() {
      const router = 'app/lib/navigation/app_router.dart';
      fx.put(router, fx.read(router).replaceAll('_authArea', '_openArea'));
    }

    test('every result carries warnings, empty when there are none', () async {
      final planned = await write([
        'add-substate',
        'cart',
        '--dry-run',
        '--json',
      ]);
      expect(planned['warnings'], isEmpty);
      final applied = await write(['add-page', 'settings', '--json']);
      expect(applied['warnings'], isEmpty);
    });

    test('a public route the guard could not take is a warning', () async {
      renameAuthArea();
      final out = await write(['add-page', 'settings', '--public', '--json']);
      expect(out['warnings'], [contains('_authArea')]);
    });

    test('in the human report it is a ⚠ line among the plan', () async {
      renameAuthArea();
      final r = await runInProcess(fx, ['add-page', 'settings', '--public']);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('⚠ --public: could not find'));
    });

    test('a field already there is a warning, not a silent success', () async {
      await write(['add-field', 'log_in', 'nickname:String?', '--json']);
      final again = await write([
        'add-field',
        'log_in',
        'nickname:String?',
        '--json',
      ]);
      expect(changes(again), isEmpty);
      expect(again['warnings'], [
        allOf(contains('"nickname" already present'), contains('--force')),
        contains('getter "nickname" already present'),
      ]);
    });
  });

  group('stdout stays parseable', () {
    test('nothing but the JSON line lands on it', () async {
      final r = await runInProcess(fx, ['add-page', 'settings', '--json']);
      expect(r.exitCode, 0);
      expect(
        const LineSplitter().convert(r.stdout).where((l) => l.isNotEmpty),
        hasLength(1),
      );
    });

    test('a refusal says nothing on stdout and exits non-zero', () async {
      // The exit code carries the whole truth, so a consumer that only needs to
      // know whether it worked never parses anything.
      expect((await runInProcess(fx, ['add-page', 'settings'])).exitCode, 0);
      final again = await runInProcess(fx, ['add-page', 'settings', '--json']);
      expect(again.exitCode, 70);
      expect(again.stdout, isEmpty);
      expect(again.stderr, contains('already exists'));
    });

    test('an unresolvable target likewise', () async {
      final r = await runInProcess(fx, [
        'add-field',
        'nope',
        '--state',
        'notThere',
        '--type',
        'String',
        '--json',
      ]);
      expect(r.exitCode, isNot(0));
      expect(r.stdout, isEmpty);
    });
  });

  test(
    'an edit that is already there is an empty changeset, not prose',
    () async {
      // "Nothing to do" is a changeset with nothing in it. Said in prose on
      // stdout — which is how `add-nav` used to say it — it corrupts the parse.
      expect(
        (await runInProcess(fx, [
          'add-selector',
          'log_in',
          'isReady',
        ])).exitCode,
        0,
      );
      final out = await write(['add-selector', 'log_in', 'isReady', '--json']);
      expect(changes(out), isEmpty);
      expect(out['applied'], isTrue);
    },
  );

  test('in-process and subprocess emit identical bytes', () async {
    // The dry run is the comparable case: it writes nothing, so the second run
    // sees the same tree as the first.
    final args = ['add-page', 'settings', '--dry-run', '--json'];
    final inProc = await runInProcess(fx, args);
    final subProc = await runFrx(fx, args);
    expect(inProc.exitCode, subProc.exitCode);
    expect(inProc.stdout, subProc.stdout as String);
    expect(inProc.stderr, subProc.stderr as String);
    expect(jsonDecode(inProc.stdout), isA<Map<String, Object?>>());
  });
}

/// The plan a human reads, rendered from the same frozen report the machine
/// format is.
void _renderingTests() => group('rendered from the frozen report', () {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('frx_report_'));
  tearDown(() => dir.deleteSync(recursive: true));

  String at(String rel) => p.join(dir.path, rel);
  WriteReport of(List<Change> changes) => WriteReport.of(
    Changeset(changes),
    command: 'probe',
    relativeTo: dir.path,
  );

  group('the human plan', () {
    test('tells create from overwrite by looking at the disk', () {
      File(at('there.dart')).writeAsStringSync('old');
      final out = of([
        WriteFile(at('fresh.dart'), 'a'),
        WriteFile(at('there.dart'), 'b'),
      ]).human(from: dir.path);
      expect(out, contains('create  fresh.dart'));
      expect(out, contains('overwrite  there.dart'));
    });

    test('names every kind of change', () {
      final out = of([
        WriteFile(at('a.dart'), 'a'),
        EditFile(at('b.dart'), before: 'x', after: 'y'),
        DeleteFile(at('c.dart')),
        DeleteDirectory(at('sub')),
        MoveFile(from: at('d.dart'), path: at('e.dart')),
      ]).human(from: dir.path);
      expect(out, contains('create  a.dart'));
      expect(out, contains('edit  b.dart'));
      expect(out, contains('delete  c.dart'));
      expect(out, contains('delete  sub${p.separator}'));
      expect(out, contains('move  d.dart → e.dart'));
    });

    test('is frozen: what it says is what the disk held when asked', () {
      // Frozen before the apply, so a plan printed afterwards does not call
      // every creation an overwrite of itself.
      final report = of([WriteFile(at('a.dart'), 'new\n')]);
      File(at('a.dart')).writeAsStringSync('new\n');
      expect(report.human(from: dir.path), contains('create  a.dart'));
      expect(report.diff(from: dir.path), contains('+new'));
    });
  });

  group('the diff', () {
    test('a new file diffs against nothing', () {
      final out = of([
        WriteFile(at('a.dart'), 'hello\n'),
      ]).diff(from: dir.path);
      expect(out, contains('+++ b/a.dart'));
      expect(out, contains('+hello'));
    });

    test('an overwrite diffs against what it replaces', () {
      File(at('a.dart')).writeAsStringSync('was\n');
      final out = of([WriteFile(at('a.dart'), 'now\n')]).diff(from: dir.path);
      expect(out, contains('-was'));
      expect(out, contains('+now'));
    });

    test('an edit diffs against the before it carries, not the disk', () {
      // The file on disk is deliberately a third value: a command computes the
      // edit up front, and a later change in the same set may already have
      // rewritten the file by the time the diff is printed.
      File(at('a.dart')).writeAsStringSync('on disk\n');
      final out = of([
        EditFile(at('a.dart'), before: 'was\n', after: 'now\n'),
      ]).diff(from: dir.path);
      expect(out, contains('-was'));
      expect(out, contains('+now'));
      expect(out, isNot(contains('on disk')));
    });

    test('deletes and moves contribute no text', () {
      final report = of([
        DeleteFile(at('a.dart')),
        DeleteDirectory(at('sub')),
        MoveFile(from: at('b.dart'), path: at('c.dart')),
      ]);
      expect(report.diff(from: dir.path), isEmpty);
    });
  });
});
