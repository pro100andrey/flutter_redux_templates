import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import '../command_runner.dart';
import '../model/page_artifact.dart';
import '../model/target_resolver.dart';
import '../scaffold/package_kind.dart';
import '../util/casing.dart';
import '../util/console.dart';
import '../workspace/frx_workspace.dart';
import 'frx_command.dart';

/// The completion engine behind the shell scripts: given the words typed so far
/// (as `rest`, after `--`), it prints one candidate per line for the last word.
/// Hidden from help — it's plumbing, not a user command.
class CompleteCommand extends Command<int> {
  @override
  String get name => '__complete';

  @override
  String get description => 'Internal: emit completion candidates.';

  @override
  bool get hidden => true;

  @override
  Future<int> run() async {
    final words = argResults!.rest;
    final current = words.isEmpty ? '' : words.last;
    // Candidates can repeat — a substate and a route may share a name — so
    // emit each match once.
    final seen = <String>{};
    for (final c in _candidates(words)) {
      if (c.startsWith(current) && seen.add(c)) {
        console.out.writeln(c);
      }
    }
    return 0;
  }

  List<String> _candidates(List<String> words) {
    // Completing the command name itself (first token).
    if (words.length <= 1) {
      return _commandNames();
    }

    final command = runner!.commands[words.first];
    if (command == null) {
      return const [];
    }
    final current = words.last;
    final prev = words[words.length - 2];

    // A flag: offer the command's long options.
    if (current.startsWith('-')) {
      return [for (final o in command.argParser.options.keys) '--$o'];
    }
    // The value of the option before it.
    if (_valueOption(command, prev) case final option?) {
      if (option.allowed != null) {
        return option.allowed!.toList();
      }
      return switch (option.name) {
        'state' => _substateNames(_locate()),
        // Existing folders only — `--dir` also accepts a new name, which no
        // completion can guess.
        'dir' => _widgetDirs(),
        _ => const [],
      };
    }
    return _positional(command, _positionalIndex(command, words));
  }

  /// What the positional at [index] of [command] can be, by what the command
  /// declares it to be ([NameArg.positionals]) — the meaning of the argument,
  /// not the name of the command, so a command gains completion by declaring
  /// what it takes.
  List<String> _positional(Command<int> command, int index) {
    if (command is! NameArg || index >= command.positionals.length) {
      return const [];
    }
    return switch (command.positionals[index]) {
      'substate' => _substateNames(_locate()),
      'from' || 'to' || 'page' => _routeNames(_locate()),
      'kind' => [for (final kind in PackageKind.values) kind.dir],
      // A name the command looks up rather than writes may be any artifact.
      'name' ||
      'old' ||
      'identifier' when !command.createsNames => _anyArtifact(),
      // A name the command is about to write, which nothing on disk predicts.
      _ => const [],
    };
  }

  /// Every substate and route name. Located once for both: the resolver walks
  /// up (and, failing that, down) for the two wiring files together.
  List<String> _anyArtifact() {
    final resolver = _locate();
    return [..._substateNames(resolver), ..._routeNames(resolver)];
  }

  /// Which positional the last of [words] is: the words between the command
  /// and it, less the options and the values they take.
  static int _positionalIndex(Command<int> command, List<String> words) {
    var index = 0;
    var onlyPositionals = false;
    for (var i = 1; i < words.length - 1; i++) {
      final word = words[i];
      if (onlyPositionals || !word.startsWith('-') || word == '-') {
        index++;
      } else if (word == '--') {
        onlyPositionals = true;
      } else if (_valueOption(command, word) != null) {
        i++; // its value is the next word
      }
    }
    return index;
  }

  /// The option [word] names when it is one that takes its value from the next
  /// word — `--state`, `-s` — or null for a flag, a `--name=value`, or a word
  /// that is not an option.
  static Option? _valueOption(Command<int> command, String word) {
    final parser = command.argParser;
    final Option? option;
    if (word.startsWith('--') && !word.contains('=')) {
      option = parser.options[word.substring(2)];
    } else if (word.length == 2 && word[0] == '-' && word[1] != '-') {
      option = parser.findByAbbreviation(word[1]);
    } else {
      option = null;
    }
    return option == null || option.isFlag ? null : option;
  }

  List<String> _commandNames() => [
    for (final c in (runner! as FrxRunner).visibleCommands) c.name,
  ];

  /// The wiring sources above the current directory, or null when even
  /// looking for them failed.
  static TargetResolver? _locate() {
    try {
      return TargetResolver.locate(null);
    } on Object catch (_) {
      return null;
    }
  }

  List<String> _substateNames(TargetResolver? resolver) => _safely(() {
    final appState = resolver?.appState;
    if (appState == null) {
      return const [];
    }

    return [
      for (final s in appState.readSubstates())
        if (s.isSubstate) Casing.parse(s.field).snake,
    ];
  });

  List<String> _widgetDirs() =>
      _safely(() => FrxWorkspace.locate().widgetDirs());

  List<String> _routeNames(TargetResolver? resolver) => _safely(() {
    final routes = resolver?.routes;
    if (routes == null) {
      return const [];
    }

    return [
      for (final r in routes.readRoutes())
        if (PageArtifact.fromRouteType(r.routeType) case final a?) a.name.snake,
    ];
  });

  /// Completion must never crash the shell — swallow any resolve/parse error.
  static List<String> _safely(List<String> Function() f) {
    try {
      return f();
    } on Object catch (_) {
      return const [];
    }
  }
}
