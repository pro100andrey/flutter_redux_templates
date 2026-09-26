import 'dart:io';

import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

void main() {
  final fx = useFixture();

  // __complete resolves substate/route names from the current directory, so run
  // it with cwd = the fixture root (and no injected --root polluting the
  // words). A subprocess, because the cwd is the whole test process's: the
  // suites running beside this one in other isolates would move with it.
  Future<List<String>> complete(List<String> words) async {
    final res = await runFrxIn(fx, ['__complete', '--', ...words]);
    expect(res.exitCode, 0, reason: res.stderr.toString());
    return (res.stdout as String)
        .split('\n')
        .where((l) => l.isNotEmpty)
        .toList();
  }

  group('completions <shell>', () {
    // `completions` has no --root option, and its script is the same wherever
    // it is asked for, so it runs in-process with nothing appended.
    test('bash script wires _frx_complete to __complete', () async {
      final res = await runInProcessBare(['completions', 'bash']);
      expect(res.exitCode, 0);
      expect(res.stdout, contains('complete -o default -F _frx_complete frx'));
      expect(res.stdout, contains('frx __complete --'));
    });

    test('zsh and fish scripts are shell-appropriate', () async {
      expect(
        (await runInProcessBare(['completions', 'zsh'])).stdout,
        contains('compdef _frx frx'),
      );
      expect(
        (await runInProcessBare(['completions', 'fish'])).stdout,
        contains('complete -c frx'),
      );
    });

    // install.sh appends `eval "$(frx completions zsh)"` to ~/.zshrc, and a
    // stock macOS zsh never runs compinit: an unguarded `compdef` printed
    // `command not found: compdef` at every new shell. The script registers
    // only where the completion system is loaded, and is silent elsewhere.
    test('the zsh script registers only when compinit has run', () async {
      final script = (await runInProcessBare(['completions', 'zsh'])).stdout;
      expect(
        script,
        contains(r'if (( $+functions[compdef] )); then compdef _frx frx; fi'),
      );

      final zsh = _which('zsh');
      if (zsh == null) {
        markTestSkipped('zsh is not installed');
        return;
      }
      // -f: no startup files, so no compinit — the stock macOS case.
      final bare = await Process.run(zsh, ['-f', '-c', script]);
      expect(bare.stderr, isEmpty);
      expect(bare.exitCode, 0);

      // And with the completion system loaded, `_frx` is what completes frx.
      final loaded = await Process.run(zsh, [
        '-f',
        '-c',
        [
          'autoload -Uz compinit && compinit -u -D',
          script,
          r'print -r -- ${_comps[frx]}',
        ].join('\n'),
      ]);
      expect(loaded.stderr, isEmpty);
      expect((loaded.stdout as String).trim(), '_frx');
    });

    test('an unknown shell is a usage error', () async {
      final res = await runInProcessBare(['completions', 'powershell']);
      expect(res.exitCode, 64);
    });
  });

  group('__complete', () {
    test(
      'completes command names, deduped and without the hidden one',
      () async {
        final all = await complete(['']);
        expect(all, containsAll(['add-substate', 'rename', 'doctor', 'which']));
        expect(all, isNot(contains('__complete')));
        expect(all.toSet().length, all.length); // no duplicates
      },
    );

    test('filters commands by prefix', () async {
      final add = await complete(['add-']);
      expect(add, isNotEmpty);
      expect(add.every((c) => c.startsWith('add-')), isTrue);
    });

    test("completes a command's flags after a dash", () async {
      final flags = await complete(['add-substate', 'x', '--']);
      expect(flags, contains('--kind'));
      expect(flags, contains('--force'));
    });

    test('completes --kind allowed values', () async {
      final kinds = await complete(['add-substate', 'x', '--kind', '']);
      expect(kinds, containsAll(['value', 'search', 'table']));
    });

    test('completes substate + route names for rename', () async {
      final names = await complete(['rename', '']);
      expect(names, contains('log_in')); // substate
      expect(names, contains('home')); // route
    });

    test('completes only substate names for add-field', () async {
      final names = await complete(['add-field', '']);
      expect(names, contains('log_in'));
      expect(names, isNot(contains('home'))); // a route is not a substate
    });

    // What a positional completes to is read off the command's declared
    // positionals, so it is the argument's meaning — not the command's name —
    // that decides. Keyed on names, `add-action <name>` was offered the
    // substates, and `add-nav`, `flow` and `add-package` were offered nothing.
    group('each positional by what it names', () {
      test('a name the command is about to write offers nothing', () async {
        expect(await complete(['add-action', '']), isEmpty);
        expect(await complete(['add-selector', 'log_in', '']), isEmpty);
        expect(await complete(['add-field', 'log_in', '']), isEmpty);
        expect(await complete(['rename', 'log_in', '']), isEmpty);
      });

      test('a page is a route', () async {
        for (final words in [
          ['add-nav', ''],
          ['add-nav', 'log_in', ''],
          ['flow', ''],
        ]) {
          final names = await complete(words);
          expect(names, contains('home'), reason: words.join(' '));
          expect(names, isNot(contains('connectivity')), reason: '$words');
        }
      });

      test('a substate is a substate, first of two', () async {
        final names = await complete(['add-selector', '']);
        expect(names, contains('connectivity'));
        expect(names, isNot(contains('home')));
      });

      test("add-package's kind is a package it can put back", () async {
        expect(
          await complete(['add-package', '']),
          containsAll(['models', 'http_client', 'storage']),
        );
      });

      test('a name looked up rather than written is any artifact', () async {
        expect(
          await complete(['which', '']),
          containsAll(['connectivity', 'home']),
        );
      });

      test("an option's value is not a positional", () async {
        // `--default 0` is one option; the word after it is still the
        // substate, and the word after `-s` is the value of --state.
        expect(
          await complete(['add-field', '--default', '0', '']),
          contains('connectivity'),
        );
        expect(await complete(['add-field', '--default', '']), isEmpty);
        expect(
          await complete(['add-action', 'ping', '-s', '']),
          contains('connectivity'),
        );
      });
    });
  });
}

/// [name]'s path on PATH, or null. Not on Windows, where no shell this file
/// runs has a script to test.
String? _which(String name) {
  if (Platform.isWindows) {
    return null;
  }
  for (final dir in (Platform.environment['PATH'] ?? '').split(':')) {
    final file = File('$dir/$name');
    if (dir.isNotEmpty && file.existsSync()) {
      return file.path;
    }
  }
  return null;
}
