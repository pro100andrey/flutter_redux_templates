// The hook is a bash script and is exercised by running it; a Windows runner
// has no bash on PATH, and the hook is not registered there either.
@TestOn('!windows')
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/paths.dart';
import 'support/temp_tree.dart';

/// The contract between `.claude/settings.json` and the hook it registers, and
/// what the hook says once a file is written.
///
/// The hook states which tools it handles twice: the matcher in `settings.json`
/// decides whether it is spawned at all, and the `case` inside the script what
/// it does then. A matcher narrower than the case is a hook that silently never
/// fires, and that has happened: the script handled `Edit` while the matcher
/// said `Write`, and six hand edits went through.
///
/// A test rather than a `doctor` check, for the reason `skills_freshness_test`
/// gives: a project made by `frx create` carries both files but nothing to
/// re-derive them from.
void main() {
  final claude = p.join(repoRoot, '.claude');
  const name = 'check-wiring.sh';
  final script = File(p.join(claude, 'hooks', name));

  test('the matcher covers every tool the hook handles, and no other', () {
    final block = RegExp(
      r'case "\$\(field tool_name\)" in\n(.*?)\nesac',
      dotAll: true,
    ).firstMatch(script.readAsStringSync());
    expect(block, isNotNull, reason: 'no case over the tool in the script');
    final handled = {
      for (final arm in RegExp(
        r'^  ([A-Z][A-Za-z |]*)\)',
        multiLine: true,
      ).allMatches(block!.group(1)!))
        ...arm.group(1)!.split('|').map((s) => s.trim()),
    };
    expect(handled, containsAll(['Write', 'Edit', 'Bash']));

    final settings =
        jsonDecode(File(p.join(claude, 'settings.json')).readAsStringSync())
            as Map<String, Object?>;
    // After the write: what is judged is the result.
    final hooks = (settings['hooks']! as Map<String, Object?>)['PostToolUse']!;
    final matchers = [
      for (final entry in (hooks as List).cast<Map<String, Object?>>())
        if ((entry['hooks']! as List).cast<Map<String, Object?>>().any(
          (h) => (h['command']! as String).endsWith(name),
        ))
          entry['matcher']! as String,
    ];
    expect(matchers, hasLength(1));
    expect(matchers.single.split('|').toSet(), handled);
  });

  group('run', () {
    final fx = useFixture(format: false);
    late TempTree away;
    late String hook;
    const state = 'business/lib/redux/log_in/models/log_in_state.dart';
    const facade = 'business/lib/redux/selectors.dart';

    setUp(() async {
      away = TempTree('frx_hook_');
      // A project has the hook in its own tree, and that is how it knows where
      // it is.
      hook = fx.put('.claude/hooks/$name', script.readAsStringSync()).path;
      // Something else in the project, built once: the command is a process.
      final snapshot = await frxSnapshot();
      final frx = away.put(
        'bin/frx',
        '#!/bin/sh\nexec "${Platform.resolvedExecutable}" "$snapshot" "\$@"\n',
      );
      Process.runSync('chmod', ['+x', frx.path]);
    });

    ProcessResult run(
      String tool,
      Map<String, Object?> input, {
      String? path,
    }) {
      final payload = away.put(
        'payload.json',
        jsonEncode({'tool_name': tool, 'tool_input': input}),
      );
      return Process.runSync(
        'bash',
        ['-c', r'bash "$0" < "$1"', hook, payload.path],
        environment: {
          'PATH': path ?? '${away.root.path}/bin:/usr/bin:/bin',
          'HOME': away.root.path,
          'TMPDIR': away.root.path,
        },
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      );
    }

    ProcessResult edited(String path) =>
        run('Edit', {'file_path': fx.file(path).path});

    void addByHand(String declaration) => fx.put(
      state,
      fx.read(state).replaceFirst('LogInState({', 'LogInState({$declaration, '),
    );

    test('a comment above a field passes', () {
      addByHand('\n    /// What was typed last.\n    /// Kept.\n   ');
      fx.put(
        state,
        fx.read(state).replaceFirst(',  String? value', ' String? value'),
      );
      final r = edited(state);
      expect(r.stderr, isEmpty);
      expect(r.exitCode, 0);
    });

    test('a field with no getter is handed back with its command', () {
      addByHand('int? attempts');
      final r = edited(state);
      expect(r.exitCode, 2, reason: 'exit 2 is what reaches the agent');
      expect(r.stderr, contains('LogInState.attempts has no getter'));
      expect(
        r.stderr,
        contains("frx add-selector log_in attempts --type 'int?'"),
      );
    });

    test('and so is a getter with no field, from either file', () {
      fx.put(
        facade,
        fx
            .read(facade)
            .replaceFirst(
              '  String? get email => _state.logIn.email;\n',
              '  String? get email => _state.logIn.email;\n'
                  '  int? get attempts => _state.logIn.attempts;\n',
            ),
      );
      for (final path in [facade, state]) {
        final r = edited(path);
        expect(r.exitCode, 2, reason: path);
        expect(r.stderr, contains('SelectLogIn.attempts reads'));
        expect(r.stderr, contains('--kind selector'));
      }
    });

    test('a file frx wires nothing into does not start it', () {
      final r = run('Write', {
        'file_path': fx.file('ui/lib/tiles/task_tile.dart').path,
      }, path: '/usr/bin:/bin');
      expect(r.exitCode, 0);
      expect(r.stderr, isEmpty);
    });

    test('a shell command is judged by what it changed, not by its text', () {
      expect(run('Bash', {'command': 'true'}).exitCode, 0);

      // Text that only names the file, which the guard before this refused.
      final names = run('Bash', {'command': 'cat > notes.md <<E\n$state\nE'});
      expect(names.exitCode, 0);
      expect(names.stderr, isEmpty);

      // A write by a route no pattern would have caught.
      sleep(const Duration(milliseconds: 20));
      addByHand('int? attempts');
      final wrote = run('Bash', {'command': 'python3 patch.py'});
      expect(wrote.exitCode, 2);
      expect(wrote.stderr, contains('LogInState.attempts'));

      // Said once: the next command did not touch it.
      expect(run('Bash', {'command': 'ls'}).exitCode, 0);
    });

    test('without frx it says so to the person, and blocks nothing', () {
      final r = run('Edit', {
        'file_path': fx.file(state).path,
      }, path: '/usr/bin:/bin');
      expect(r.exitCode, 1);
      expect(r.stderr, contains('frx is not on PATH'));
    });

    test('an frx from before `check` is named, with the way out', () {
      final old = away.put(
        'bin/frx',
        '#!/bin/sh\n[ "\$1" = --version ] && echo "frx 0.3.7" && exit\n'
            'echo "Could not find a command named" >&2\nexit 64\n',
      );
      Process.runSync('chmod', ['+x', old.path]);
      final r = edited(state);
      expect(r.exitCode, 1);
      expect(r.stderr, contains('frx 0.3.7 has no `check`'));
      expect(r.stderr, contains('frx upgrade'));
    });
  });
}
