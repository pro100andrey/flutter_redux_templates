import 'package:args/command_runner.dart';

/// Prints nothing, for the shell profiles that still ask.
///
/// Up to 0.3.7 `install.sh` appended `eval "$(frx completions zsh)"` to the
/// user's profile. frx no longer completes in a shell, but `frx upgrade` does
/// not touch that line — and an unknown command there would print a usage error
/// at every new terminal.
class CompletionsCommand extends Command<int> {
  @override
  String get name => 'completions';

  @override
  String get description => 'Prints nothing, for profiles that still ask.';

  @override
  bool get hidden => true;

  @override
  Future<int> run() async => 0;
}
