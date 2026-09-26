/// The declaration `frx batch` takes, validated into the intents it lists.
///
/// **The input is a declaration of intents** — the commands you would have
/// typed, as data. A file is reviewable, diffable and committable; standard
/// input suits an agent generating one.
///
/// **It is deliberately not the changeset format.** A changeset describes file
/// operations; a batch declares intents. Feeding a changeset back in would mean
/// "apply exactly these file edits", bypassing the readers that derive them —
/// and deriving the edits rather than being told them is where frx's value
/// lives. The appealing symmetry of "plan out, plan in" was examined and
/// withdrawn.
library;

import 'dart:convert';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'frx_command.dart';

/// One declared intent, as the argv it becomes.
class Intent {
  Intent(this.argv);

  final List<String> argv;

  /// How the intent reads in a report — the command line it stands for.
  String get description => argv.join(' ');
}

/// Flags that decide *when or whether* the batch writes. They belong to the
/// batch, so an intent carrying one is refused rather than quietly obeyed —
/// a per-intent `--dry-run` would mean the batch was partly a rehearsal.
const _batchOwned = {'dry-run', 'apply', 'json', 'build-runner', 'format'};

/// The declaration, validated. Throws [FormatException] with what to fix.
///
/// **Scope is the additive commands only** — every creation command,
/// including the field, selector and navigation commands, which are the
/// ordering case and cannot be excluded without removing the point. Rename
/// and removal stay out: a declaration file that deletes artifacts is a
/// different class of risk, nothing asked for it, and the asymmetry runs one
/// way — widening later is additive, narrowing after release is a break.
///
/// [commands] is the runner's, keyed by alias as well as by name, so an
/// intent may say `as` wherever it could say `add-substate` — it is the
/// command you would have typed. It is judged, and reported, by the name.
List<Intent> parseBatchDeclaration(
  String raw, {
  required Map<String, Command<Object?>> commands,
}) {
  final Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException catch (e) {
    throw FormatException('the declaration is not valid JSON: ${e.message}');
  }

  if (decoded is! Map<String, Object?>) {
    throw const FormatException(
      'the declaration must be an object with an "intents" list.',
    );
  }
  final list = decoded['intents'];
  if (list is! List) {
    throw const FormatException('"intents" must be a list.');
  }

  if (list.isEmpty) {
    throw const FormatException('"intents" is empty — nothing to wire.');
  }

  final intents = <Intent>[];
  for (var i = 0; i < list.length; i++) {
    final where = 'intent ${i + 1}';
    final entry = list[i];
    if (entry is! Map<String, Object?>) {
      throw FormatException('$where must be an object.');
    }

    final typed = entry['command'];
    if (typed is! String || typed.isEmpty) {
      throw FormatException('$where has no "command".');
    }
    final command = commands[typed]?.name ?? typed;
    _refuse(where, command);
    final flags = commands[command]?.argParser.options ?? const {};

    final args = <String>[];
    switch (entry['args']) {
      case null:
        break;
      case final List<Object?> raw:
        for (final a in raw) {
          if (a is! String) {
            throw FormatException(
              '$where: every "args" entry must be a string.',
            );
          }
          args.add(a);
        }
      default:
        throw FormatException('$where: "args" must be a list of strings.');
    }

    final options = <String>[];
    switch (entry['options']) {
      case null:
        break;
      case final Map<String, Object?> raw:
        for (final option in raw.entries) {
          options.addAll(
            _flag(where, option.key, option.value, flags[option.key]),
          );
        }
      default:
        throw FormatException('$where: "options" must be an object.');
    }

    final argv = [command, ...args, ...options];
    // Checked over the whole argv, not over `options` alone: a flag spelled
    // into `args` reaches the command just the same, and `--dry-run` smuggled
    // in that way made an intent silently a rehearsal — the batch reported
    // success and wrote nothing.
    _refuseBatchFlags(where, argv);
    _refuseHelp(where, argv);
    intents.add(Intent(argv));
  }
  return intents;
}

/// Refuses a command that is not a creation command, saying which it is.
void _refuse(String where, String command) {
  const destructive = {
    'rename': 'renaming moves files and rewrites references',
    'remove': 'removal deletes artifacts',
  };
  if (destructive[command] case final why?) {
    throw FormatException(
      '$where: "$command" is not allowed in a batch — $why, and a '
      'declaration '
      'file that does it is a different class of risk. Run it on its own.',
    );
  }
  if (command == 'new') {
    throw FormatException(
      '$where: "new" is the interactive wizard; it prints the flag-driven '
      'command it would run — declare that instead.',
    );
  }
  if (createdKindOf(command) == null) {
    throw FormatException(
      '$where: "$command" is not a creation command. A batch wires '
      'artifacts; '
      'reading and auditing commands are not part of one.',
    );
  }
}

/// Refuses an intent that carries a flag deciding *when or whether* the batch
/// writes, however it was spelled.
void _refuseBatchFlags(String where, List<String> argv) {
  for (final arg in argv) {
    if (!arg.startsWith('--')) {
      continue;
    }
    // `--flag`, `--no-flag` and `--flag=value` all name the same flag.
    final named = arg.substring(2).split('=').first;
    final bare = named.startsWith('no-') ? named.substring(3) : named;
    if (_batchOwned.contains(bare)) {
      throw FormatException(
        '$where: "$bare" belongs to the batch, not to an intent — pass it to '
        '`frx batch` instead.',
      );
    }
  }
}

/// Refuses an intent that asks for its command's usage.
///
/// `args` answers `--help` by printing the usage with `print()` and running
/// nothing: past the console the batch captures, into the one object a
/// `--json` consumer parses, and back as a null the batch counted as the
/// intent succeeding. A declaration wires artifacts; the usage is
/// `frx <command> --help`'s to show.
void _refuseHelp(String where, List<String> argv) {
  for (final arg in argv) {
    if (arg == '--') {
      return;
    }
    if (arg == '-h' || arg == '--help' || arg == '--no-help') {
      throw FormatException(
        '$where asks for help, which runs nothing — read it with '
        '`frx ${argv.first} --help` and declare the intent itself.',
      );
    }
  }
}

/// One `options` entry as argv. A bool is a flag, a list is repeated.
///
/// `false` is the flag's negation where [option] has one, and nothing where
/// it does not: a flag that cannot be negated is off until it is given, so
/// "false" says what leaving it out says, and `--no-public` is a flag `args`
/// refuses — the whole batch with it.
List<String> _flag(String where, String key, Object? value, Option? option) =>
    switch (value) {
      true => ['--$key'],
      false
          when option != null &&
              option.isFlag &&
              !(option.negatable ?? false) =>
        const [],
      false => ['--no-$key'],
      final String s => ['--$key', s],
      final num n => ['--$key', '$n'],
      final List<Object?> many => [
        for (final v in many) ...['--$key', '$v'],
      ],
      _ => throw FormatException(
        '$where: "$key" must be a string, a number, a boolean or a list.',
      ),
    };
