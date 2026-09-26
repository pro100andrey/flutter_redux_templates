import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'commands/add_action_command.dart';
import 'commands/add_connector_command.dart';
import 'commands/add_enum_command.dart';
import 'commands/add_field_command.dart';
import 'commands/add_model_command.dart';
import 'commands/add_nav_command.dart';
import 'commands/add_package_command.dart';
import 'commands/add_page_command.dart';
import 'commands/add_retrofit_command.dart';
import 'commands/add_selector_command.dart';
import 'commands/add_service_command.dart';
import 'commands/add_substate_command.dart';
import 'commands/add_tabs_command.dart';
import 'commands/add_theme_extension_command.dart';
import 'commands/add_widget_command.dart';
import 'commands/batch_command.dart';
import 'commands/complete_command.dart';
import 'commands/completions_command.dart';
import 'commands/create_command.dart';
import 'commands/doctor_command.dart';
import 'commands/flow_command.dart';
import 'commands/graph_command.dart';
import 'commands/list_mixins_command.dart';
import 'commands/list_routes_command.dart';
import 'commands/list_substates_command.dart';
import 'commands/list_widget_dirs_command.dart';
import 'commands/new_command.dart';
import 'commands/remove_command.dart';
import 'commands/rename_command.dart';
import 'commands/update_skills_command.dart';
import 'commands/upgrade_command.dart';
import 'commands/watch_command.dart';
import 'commands/which_command.dart';
import 'config/frx_config.dart';
import 'engine/changeset.dart';
import 'util/console.dart';
import 'util/refusal.dart';
import 'util/version.dart';

/// Root of the `frx` CLI — the dev toolbox for this Flutter Redux monorepo.
///
/// Commands are added here. Each command is a [Command] subclass under
/// `commands/` and returns an `int` exit code.
class FrxRunner extends CommandRunner<int> {
  FrxRunner()
    : super('frx', 'Dev CLI for the Flutter Redux monorepo (AST-based).') {
    argParser.addFlag(
      'version',
      negatable: false,
      help: 'Print the frx version and exit.',
    );
    addCommand(ListSubstatesCommand());
    addCommand(AddSubstateCommand());
    addCommand(ListRoutesCommand());
    addCommand(ListWidgetDirsCommand());
    addCommand(ListMixinsCommand());
    addCommand(AddPageCommand());
    addCommand(AddActionCommand());
    addCommand(AddFieldCommand());
    addCommand(AddWidgetCommand());
    addCommand(AddConnectorCommand());
    addCommand(AddNavCommand());
    addCommand(AddModelCommand());
    addCommand(AddEnumCommand());
    addCommand(AddSelectorCommand());
    addCommand(AddServiceCommand());
    addCommand(AddRetrofitCommand());
    addCommand(AddThemeExtensionCommand());
    addCommand(AddPackageCommand());
    addCommand(AddTabsCommand());
    addCommand(NewCommand());
    addCommand(CreateCommand());
    addCommand(BatchCommand());
    addCommand(RemoveCommand());
    addCommand(RenameCommand());
    addCommand(WhichCommand());
    addCommand(UpgradeCommand());
    addCommand(WatchCommand());
    addCommand(CompletionsCommand());
    addCommand(CompleteCommand());
    addCommand(FlowCommand());
    addCommand(GraphCommand());
    addCommand(UpdateSkillsCommand());
    addCommand(DoctorCommand());
  }

  /// Short-circuits `--version` before command dispatch so `frx --version`
  /// works on its own (no subcommand required). Prints `frx <version>` — the
  /// VSCode extension parses this line to resolve and verify the binary.
  @override
  Future<int?> runCommand(ArgResults topLevelResults) {
    if (topLevelResults.flag('version')) {
      console.out.writeln('frx $frxVersion');
      return Future<int?>.value(0);
    }
    return super.runCommand(topLevelResults);
  }

  /// Every command a user can type, once each and in registration order.
  ///
  /// [commands] is keyed by alias as well as by name, so its values repeat a
  /// command once per alias, and it lists `__complete`, which is the shell's
  /// rather than the user's. The skills and the completer both want the same
  /// answer, and each had spelled the walk.
  Iterable<Command<int>> get visibleCommands =>
      {...commands.values}.where((c) => !c.hidden);

  /// You used it wrong: bad flags, an unknown kind, an ambiguous name.
  ///
  /// sysexits.h's `EX_USAGE`. Named because the editor reads it back —
  /// `artifact.ts` raises a disambiguation picker on it — so it travels into
  /// `contract.ts` rather than being spelled as a bare number on both sides.
  static const exitUsage = 64;

  /// It could not be done: not inside a project, a shape frx cannot wire, a
  /// changeset that failed and was rolled back.
  ///
  /// sysexits.h's `EX_SOFTWARE`. `scaffold.ts` keys on it to offer an
  /// overwrite.
  static const exitFailure = 70;

  /// Runs the CLI, mapping argument-parsing problems to [exitUsage] and
  /// "cannot be done here" to [exitFailure], so shells and CI can distinguish
  /// "you used it wrong" from a real failure.
  Future<int> runFrx(List<String> args) async {
    try {
      return await run(args) ?? 0;
    } on UsageException catch (e) {
      console.err.writeln(e.message);
      console.err.writeln();
      console.err.writeln(e.usage);
      return exitUsage;
    } on FrxRefusal catch (e) {
      // Commands throw FrxRefusal for user-facing "can't do this here" cases
      // (project not found, an AppState/selectors shape we can't wire). Surface
      // the message cleanly instead of letting it escape as an unhandled crash.
      console.err.writeln('✗ ${e.message}');
      return exitFailure;
    } on ApplyFailure catch (e) {
      // Caught here rather than per command because the guarantee being
      // reported — the tree is as it was — is the applier's, not any one
      // command's, and three call sites reach it: the writing-command tail,
      // `rename`, and the audit's orphan fixer. A non-zero exit is the whole
      // truth for a consumer that only needs to know whether it worked.
      console.err.writeln('✗ ${e.message}');
      return exitFailure;
    }
  }

  /// Dispatches [args] with the `.frxrc` defaults applied.
  ///
  /// Here rather than in [runFrx], because [runFrx] is only the top of the
  /// process: `batch` and `new` build a command line and hand it back to the
  /// runner, and a default applied only on the way in from the shell was one
  /// the project set and a batch quietly ignored.
  @override
  Future<int?> run(Iterable<String> args) =>
      super.run(_withConfigDefaults(args.toList()));

  /// Applies `.frxrc` project defaults to [args] before dispatch — for the
  /// resolved command only, and only for flags the user didn't set.
  List<String> _withConfigDefaults(List<String> args) {
    final cmdName = args.firstWhere(
      (a) => !a.startsWith('-'),
      orElse: () => '',
    );
    if (cmdName.isEmpty) {
      return args;
    }
    // Keyed by alias as well as by name: `addCommand` registers every one.
    final command = commands[cmdName];
    if (command == null) {
      return args;
    }

    final config = FrxConfig.load(startDir: _rootArg(args));
    return config.applyTo(args, command.name, command.argParser.options);
  }

  /// The `--root <dir>` / `--root=<dir>` value in [args], if any — so `.frxrc`
  /// is looked up from the same place the command searches.
  static String? _rootArg(List<String> args) {
    for (var i = 0; i < args.length; i++) {
      if (args[i] == '--root' && i + 1 < args.length) {
        return args[i + 1];
      }
      if (args[i].startsWith('--root=')) {
        return args[i].substring('--root='.length);
      }
    }
    return null;
  }
}
