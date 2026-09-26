import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/commands/batch_declaration.dart';
import 'package:tools/src/engine/dart_process.dart';
import 'package:tools/src/util/console.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';
import 'support/shape.dart';

/// A feature's worth of artifacts, declared once and wired in **one
/// transaction**.
///
/// The properties worth pinning are the ones a batch exists for: that a failure
/// at the fifth intent leaves nothing of the first four, that the order written
/// is the order applied, and that what a batch refuses it refuses with a
/// reason.
void main() {
  late Fixture fx;

  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  late Directory outside;

  setUp(() => outside = Directory.systemTemp.createTempSync('frx_batch_'));
  tearDown(() => outside.deleteSync(recursive: true));

  /// Writes a declaration file **outside** the fixture and returns its path.
  ///
  /// Outside because the tests compare the tree byte for byte, and a
  /// declaration sitting inside it would be a change the batch did not make.
  String declare(List<Map<String, Object?>> intents) {
    final file = File(p.join(outside.path, 'feature.json'))
      ..writeAsStringSync(jsonEncode({'intents': intents}));
    return file.path;
  }

  /// A file for a malformed-declaration case, likewise outside the fixture.
  String malformed(String body) {
    final file = File(p.join(outside.path, 'bad.json'))
      ..writeAsStringSync(body);
    return file.path;
  }

  /// Every path under the fixture, files as bytes and directories as null.
  Map<String, List<int>?> tree() {
    final out = <String, List<int>?>{};
    for (final e in fx.root.listSync(recursive: true, followLinks: false)) {
      out[p.relative(e.path, from: fx.root.path)] = e is File
          ? e.readAsBytesSync()
          : null;
    }
    return out;
  }

  Future<Ran> batch(List<String> args) => runInProcess(fx, ['batch', ...args]);

  test('a batch names its changes the way its commands do', () async {
    // It printed `write` for everything, off the transaction's flat path list,
    // where the same change is `create`, `edit` or `move` in every
    // single-command plan and in the batch's own `--json`. Two vocabularies for
    // one set of operations, decided by whether you ran the commands together.
    final r = await batch([
      declare([
        {
          'command': 'add-substate',
          'args': ['cart'],
        },
      ]),
    ]);
    expect(r.exitCode, 0, reason: r.stderr);

    final redux = p.join('business', 'lib', 'redux');
    expect(
      r.stdout,
      contains('create  ${p.join(redux, 'cart', 'models', 'cart_state.dart')}'),
      reason: 'the verb, and a path relative to the repo root',
    );
    expect(
      r.stdout,
      contains('edit  ${p.join(redux, 'app_state.dart')}'),
      reason: 'wiring an existing file is an edit, not a write',
    );
    expect(
      r.stdout,
      isNot(contains('  write  ')),
      reason: 'no verb of its own',
    );
  });

  group('one transaction', () {
    test('a whole feature is wired in written order', () async {
      final r = await batch([
        declare([
          {
            'command': 'add-substate',
            'args': ['cart'],
            'options': {'kind': 'table'},
          },
          {
            'command': 'add-page',
            'args': ['checkout'],
            'options': {'public': true},
          },
          {
            'command': 'add-action',
            'args': ['checkout'],
            'options': {'state': 'cart', 'kind': 'waiting'},
          },
        ]),
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
        isTrue,
      );
      expect(fx.file('ui/lib/pages/checkout_page.dart').existsSync(), isTrue);
      expect(
        fx.read('app/lib/navigation/app_router.dart'),
        contains('CheckoutRoute'),
      );
      expect(r.stdout, contains('3 intent(s)'));
    });

    test('a failure at the last intent leaves nothing of the first', () async {
      // The whole point: eight invocations are eight rollback boundaries, and a
      // failure at the fifth leaves the first four applied.
      final before = tree();
      final r = await batch([
        declare([
          {
            'command': 'add-substate',
            'args': ['cart'],
          },
          {
            'command': 'add-page',
            'args': ['checkout'],
          },
          // `add-action` refuses a substate that is not there.
          {
            'command': 'add-action',
            'args': ['save'],
            'options': {'state': 'nowhere'},
          },
        ]),
      ]);
      expect(r.exitCode, isNot(0));
      expect(tree(), before, reason: 'the tree is byte-identical');
    });

    test('the failure names the intent and what it needed', () async {
      final r = await batch([
        declare([
          {
            'command': 'add-action',
            'args': ['save'],
            'options': {'state': 'nowhere'},
          },
        ]),
      ]);
      expect(r.stderr, contains('intent 1 of 1'));
      expect(r.stderr, contains('add-action save'));
      expect(r.stderr, contains('Nothing was written'));
      expect(
        r.stderr,
        contains('order written'),
        reason: 'the author is told what to fix, not just that it broke',
      );
    });

    group('an unwind that fails is said, and the exit says it', () {
      // The router is edited by `add-page` and restored by the unwind; the
      // probe lets the edit through and refuses the restore, which is what a
      // file locked by an editor between the two looks like.
      Future<Ran> withRestoreRefused(Future<Ran> Function() body) =>
          IOOverrides.runWithIOOverrides(body, _RefuseRestoring('app_router'));

      final checkout = {
        'command': 'add-page',
        'args': ['checkout'],
      };

      test('after a dry run', () async {
        final r = await withRestoreRefused(
          () => batch([
            declare([checkout]),
            '--dry-run',
            '--no-format',
          ]),
        );
        expect(r.exitCode, 70, reason: r.stdout);
        expect(r.stderr, contains('restore'));
        expect(r.stderr, contains('app_router.dart'));
        expect(r.stdout, isNot(contains('nothing kept')));
      });

      test('after a failed intent', () async {
        final r = await withRestoreRefused(
          () => batch([
            declare([
              checkout,
              {
                'command': 'add-action',
                'args': ['save'],
                'options': {'state': 'nowhere'},
              },
            ]),
            '--no-format',
          ]),
        );
        expect(r.exitCode, 70, reason: r.stderr);
        expect(r.stderr, contains('app_router.dart'));
        expect(r.stderr, isNot(contains('Nothing was written')));
      });
    });

    test(
      'the ordering case: the action after its substate, not before',
      () async {
        // Ordered wrongly it fails; ordered rightly the same intents succeed.
        // That asymmetry is the reason topological sorting was rejected —
        // silently reordering would hide a prerequisite that belongs to the
        // architecture, not to frx's internals.
        final wrong = await batch([
          declare([
            {
              'command': 'add-action',
              'args': ['save'],
              'options': {'state': 'cart'},
            },
            {
              'command': 'add-substate',
              'args': ['cart'],
            },
          ]),
        ]);
        expect(wrong.exitCode, isNot(0));
        expect(
          Directory(fx.path('business/lib/redux/cart')).existsSync(),
          isFalse,
        );

        final right = await batch([
          declare([
            {
              'command': 'add-substate',
              'args': ['cart'],
            },
            {
              'command': 'add-action',
              'args': ['save'],
              'options': {'state': 'cart'},
            },
          ]),
        ]);
        expect(right.exitCode, 0, reason: right.stderr);
        expect(
          fx
              .file('business/lib/redux/cart/actions/save_action.dart')
              .existsSync(),
          isTrue,
        );
      },
    );
  });

  group('the declaration', () {
    test('is read from standard input too', () async {
      final captured = CapturedConsole(
        input: jsonEncode({
          'intents': [
            {
              'command': 'add-substate',
              'args': ['cart'],
            },
          ],
        }),
      );
      final code = await withConsole(
        captured,
        () => FrxRunner().runFrx(['batch', '-', '--root', fx.root.path]),
      );
      expect(code, 0, reason: captured.errors);
      expect(
        fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
        isTrue,
      );
    });

    test('malformed JSON is reported without applying anything', () async {
      final before = tree();
      final r = await batch([malformed('{ this is not json')]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('not valid JSON'));
      expect(tree(), before);
    });

    test('an empty or shapeless declaration says what is wrong', () async {
      for (final (body, complaint) in [
        ('{"intents": []}', 'nothing to wire'),
        ('{"intents": {}}', 'must be a list'),
        ('[]', 'must be an object'),
        ('{"intents": [{"args": ["x"]}]}', 'no "command"'),
        (
          '{"intents": [{"command": "add-page", "args": "x"}]}',
          'list of strings',
        ),
      ]) {
        final r = await batch([malformed(body)]);
        expect(r.exitCode, 64, reason: body);
        expect(r.stderr, contains(complaint), reason: body);
      }
    });

    test('a missing file is reported, not crashed on', () async {
      final r = await batch([p.join(outside.path, 'nope.json')]);
      expect(r.exitCode, 70);
      expect(r.stderr, contains('could not read the declaration'));
    });
  });

  group('what a batch refuses', () {
    test('rename and removal, each with its reason', () async {
      for (final (command, reason) in [
        ('rename', 'rewrites references'),
        ('remove', 'deletes artifacts'),
      ]) {
        final r = await batch([
          declare([
            {
              'command': command,
              'args': ['a', 'b'],
            },
          ]),
        ]);
        expect(r.exitCode, 64, reason: command);
        expect(r.stderr, contains(reason), reason: command);
        expect(
          r.stderr,
          contains('different class of risk'),
          reason: 'refused with a reason rather than silently ignored',
        );
      }
    });

    test('a command that is not a creation command', () async {
      final r = await batch([
        declare([
          {'command': 'doctor'},
        ]),
      ]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('not a creation command'));
    });

    test('an alias is its command, for what it admits and refuses', () async {
      // `as` is `add-substate` on the command line, and a declaration is the
      // commands you would have typed. Read by its spelling, it was called
      // "not a creation command" — and `rm` was refused for the wrong reason.
      final ok = await batch([
        declare([
          {
            'command': 'as',
            'args': ['cart'],
          },
          {
            'command': 'ap',
            'args': ['checkout'],
          },
        ]),
        '--dry-run',
      ]);
      expect(ok.exitCode, 0, reason: ok.stderr);
      expect(ok.stdout, contains('• add-substate cart'));
      expect(ok.stdout, contains('• add-page checkout'));

      final rm = await batch([
        declare([
          {
            'command': 'rm',
            'args': ['cart'],
          },
        ]),
      ]);
      expect(rm.exitCode, 64);
      expect(rm.stderr, contains('"remove" is not allowed in a batch'));
    });

    test('the wizard, pointing at what to declare instead', () async {
      final r = await batch([
        declare([
          {'command': 'new'},
        ]),
      ]);
      expect(r.exitCode, 64);
      expect(r.stderr, contains('interactive wizard'));
    });

    test('an intent carrying a flag that belongs to the batch', () async {
      // The dry-run gate is the batch's. A per-intent one would mean the batch
      // was partly a rehearsal.
      for (final flag in ['dry-run', 'json', 'build-runner']) {
        final r = await batch([
          declare([
            {
              'command': 'add-substate',
              'args': ['cart'],
              'options': {flag: true},
            },
          ]),
        ]);
        expect(r.exitCode, 64, reason: flag);
        expect(r.stderr, contains('belongs to the batch'), reason: flag);
      }
    });

    test('the same flag spelled into args, however it is spelled', () async {
      // Checking `options` alone left the gate wide open: a `--dry-run` written
      // positionally reached the command just the same, and the batch reported
      // success having written nothing.
      final before = tree();
      for (final smuggled in [
        '--dry-run',
        '--json',
        '--no-format',
        '--build-runner',
      ]) {
        final r = await batch([
          declare([
            {
              'command': 'add-substate',
              'args': ['cart', smuggled],
            },
          ]),
        ]);
        expect(r.exitCode, 64, reason: smuggled);
        expect(r.stderr, contains('belongs to the batch'), reason: smuggled);
        expect(tree(), before, reason: smuggled);
      }
    });

    test('an intent asking for help, however it is spelled', () async {
      // args prints the usage with print(), past the captured console and into
      // a --json consumer's one object, and returns null — which the batch
      // counted as the intent succeeding, having written nothing.
      final before = tree();
      for (final intent in [
        {
          'command': 'add-page',
          'args': ['checkout'],
          'options': {'help': true},
        },
        {
          'command': 'add-page',
          'args': ['checkout', '-h'],
        },
        {
          'command': 'add-page',
          'args': ['checkout', '--help'],
        },
      ]) {
        final r = await batch([
          declare([intent]),
          '--json',
        ]);
        expect(r.exitCode, 64, reason: '$intent');
        expect(r.stderr, contains('help'), reason: '$intent');
        expect(r.stdout, isEmpty, reason: '$intent');
        expect(tree(), before, reason: '$intent');
      }
    });
  });

  group('an intent option set to false', () {
    test('is left off for a flag that cannot be negated', () async {
      // `--no-public` is not a flag args knows, so the whole batch was a
      // usage error for an option that says what leaving it off says.
      final r = await batch([
        declare([
          {
            'command': 'add-page',
            'args': ['checkout'],
            'options': {'public': false},
          },
        ]),
        '--no-format',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(
        fx.read('app/lib/navigation/app_router.dart'),
        isNot(contains('CheckoutRoute.name')),
      );
    });

    test('is the negation for a flag that has one', () {
      final intents = parseBatchDeclaration(
        jsonEncode({
          'intents': [
            {
              'command': 'add-field',
              'args': ['log_in', 'nickname:String?'],
              'options': {'selector': false},
            },
          ],
        }),
        commands: FrxRunner().commands,
      );
      expect(intents.single.argv, contains('--no-selector'));
    });
  });

  group('the dry run', () {
    test('emits one combined plan in the machine write format', () async {
      final r = await batch([
        declare([
          {
            'command': 'add-substate',
            'args': ['cart'],
          },
          {
            'command': 'add-page',
            'args': ['checkout'],
          },
        ]),
        '--dry-run',
        '--json',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      final out = jsonDecode(r.stdout) as Map<String, Object?>;
      expect(out['command'], 'batch');
      expect(out['applied'], isFalse);
      final changes = (out['changes']! as List).cast<Map<String, Object?>>();
      // One object for the whole batch: a batch applied completely or not at
      // all, so several results would suggest a partial state that cannot
      // happen.
      expect(
        changes.map((c) => c['path']).join(' '),
        allOf(contains('cart_state.dart'), contains('checkout_page.dart')),
      );
      expect(changes.every((c) => c.containsKey('op')), isTrue);
    });

    test('keeps nothing — the tree is as it was', () async {
      final before = tree();
      final r = await batch([
        declare([
          {
            'command': 'add-substate',
            'args': ['cart'],
          },
          {
            'command': 'add-page',
            'args': ['checkout'],
          },
        ]),
        '--dry-run',
      ]);
      expect(r.exitCode, 0, reason: r.stderr);
      expect(r.stdout, contains('nothing kept'));
      expect(tree(), before);
    });

    test(
      'plans an intent that only exists once an earlier one has run',
      () async {
        // Planning each intent against the untouched tree could not do this:
        // `add-action` refuses a substate that is not there yet.
        final r = await batch([
          declare([
            {
              'command': 'add-substate',
              'args': ['cart'],
            },
            {
              'command': 'add-action',
              'args': ['save'],
              'options': {'state': 'cart'},
            },
          ]),
          '--dry-run',
          '--json',
        ]);
        expect(r.exitCode, 0, reason: r.stderr);
        final changes =
            ((jsonDecode(r.stdout) as Map<String, Object?>)['changes']! as List)
                .cast<Map<String, Object?>>();
        expect(
          changes.map((c) => c['path']).join(' '),
          contains('save_action.dart'),
          reason: 'the second intent was planned against the first one applied',
        );
      },
    );
  });

  test('the applied result is one object with the marker flipped', () async {
    final intents = [
      {
        'command': 'add-substate',
        'args': ['cart'],
      },
    ];
    final planned = await batch([declare(intents), '--dry-run', '--json']);
    final applied = await batch([declare(intents), '--json']);
    expect(applied.exitCode, 0, reason: applied.stderr);

    expectSameShape(
      jsonDecode(planned.stdout) as Map<String, Object?>,
      jsonDecode(applied.stdout) as Map<String, Object?>,
    );
  });

  test('a build that fails fails the batch', () async {
    // The files are written either way; what the exit code owes a script is
    // whether the codegen after them worked, as it does for a single command.
    final bin = Directory.systemTemp.createTempSync('frx_batch_dart_');
    addTearDown(() => bin.deleteSync(recursive: true));
    final dart = File(p.join(bin.path, 'dart'))
      ..writeAsStringSync('#!/bin/sh\n[ "\$1" = run ] && exit 3\nexit 0\n');
    Process.runSync('chmod', ['+x', dart.path]);

    final r = await withDartTool(
      DartTool(dart.path),
      () => batch([
        declare([
          {
            'command': 'add-substate',
            'args': ['cart'],
          },
        ]),
        '--build-runner',
        '--no-format',
      ]),
    );

    expect(r.exitCode, 3, reason: r.stderr);
    expect(
      fx.file('business/lib/redux/cart/models/cart_state.dart').existsSync(),
      isTrue,
      reason: 'a failed build unwinds nothing — the batch was applied',
    );
  }, testOn: 'posix');

  test('every package is built, a dependency first, and a failure stops '
      'none of the others', () async {
    // The intents write app first and business second; app depends on
    // business, so business builds first — and app failing still leaves
    // business built, and says which one failed.
    fx.put('app/pubspec.yaml', '''
name: app
dependencies:
  business:
    path: ../business
''');
    final bin = Directory.systemTemp.createTempSync('frx_batch_dart_');
    addTearDown(() => bin.deleteSync(recursive: true));
    final log = File(p.join(bin.path, 'builds.log'));
    final dart = File(p.join(bin.path, 'dart'))
      ..writeAsStringSync(
        '#!/bin/sh\n'
        '[ "\$1" = run ] || exit 0\n'
        'basename "\$(pwd)" >> ${log.path}\n'
        '[ "\$(basename "\$(pwd)")" = app ] && exit 3\n'
        'exit 0\n',
      );
    Process.runSync('chmod', ['+x', dart.path]);

    final r = await withDartTool(
      DartTool(dart.path),
      () => batch([
        declare([
          {
            'command': 'add-page',
            'args': ['checkout'],
          },
          {
            'command': 'add-substate',
            'args': ['cart'],
          },
        ]),
        '--build-runner',
        '--no-format',
      ]),
    );

    expect(r.exitCode, 3, reason: r.stderr);
    expect(log.readAsLinesSync(), ['business', 'app']);
    expect(r.stdout, contains('✓ built business'));
    expect(r.stdout, contains('✗ build failed in app (exit 3)'));
  }, testOn: 'posix');

  test('codegen runs once for the batch, not once per intent', () async {
    // Two intents whose artifacts need generating in the same package. Without
    // `--build-runner` the hint is printed, which is what tells us how many
    // builds a batch would have run.
    final r = await batch([
      declare([
        {
          'command': 'add-substate',
          'args': ['cart'],
        },
        {
          'command': 'add-substate',
          'args': ['orders'],
        },
      ]),
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    // One build step for the batch. Counted as the number of package
    // directories named, not as occurrences of "build_runner": around a live
    // watch the report says the words twice for the one step it stood down
    // from.
    expect(
      RegExp(r'cd \S*business').allMatches(r.stdout).length,
      lessThanOrEqualTo(1),
      reason: 'one build step for the batch',
    );
  });
}

/// Hands out every file as it is, except that one whose path contains
/// [fragment] refuses `writeAsBytesSync` — the call the transaction's unwind
/// restores a file with, and one no write it applies makes.
final class _RefuseRestoring extends IOOverrides {
  _RefuseRestoring(this.fragment);

  final String fragment;

  @override
  File createFile(String path) {
    final real = super.createFile(path);
    return path.contains(fragment) ? _NoRestore(real) : real;
  }
}

class _NoRestore implements File {
  _NoRestore(this._real);

  final File _real;

  @override
  String get path => _real.path;

  @override
  Uri get uri => _real.uri;

  @override
  Directory get parent => _real.parent;

  @override
  File get absolute => _NoRestore(_real.absolute);

  @override
  bool existsSync() => _real.existsSync();

  @override
  FileStat statSync() => _real.statSync();

  @override
  DateTime lastModifiedSync() => _real.lastModifiedSync();

  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      _real.readAsStringSync(encoding: encoding);

  @override
  Uint8List readAsBytesSync() => _real.readAsBytesSync();

  @override
  void writeAsStringSync(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) => _real.writeAsStringSync(
    contents,
    mode: mode,
    encoding: encoding,
    flush: flush,
  );

  @override
  void writeAsBytesSync(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) => throw FileSystemException('the probe refuses to restore it', path);

  @override
  Object? noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('the probe has no ${invocation.memberName}');
}
