import 'package:args/command_runner.dart';

import '../config/frx_config.dart';
import '../scaffold/artifact_templates.dart';
import '../scaffold/widget_scaffold.dart';
import '../util/console.dart';
import '../util/exit_codes.dart';
import '../util/prompt.dart' as prompt;
import '../workspace/frx_workspace.dart';
import 'add_widget_command.dart';
import 'options.dart';

/// `frx new` — an interactive wizard over the scaffolders: pick an artifact,
/// answer a few prompts, and the equivalent flag-driven command runs. The
/// built command line is echoed first, so the wizard doubles as a tutor for
/// the direct CLI.
///
/// **What a command takes is read off the command**, not restated here: the
/// menu's descriptions, each `--kind` menu and whether to ask about codegen
/// come from the target's own parser. A copy drifts: a flag renamed on the
/// command stays spelled the old way here, and one the command comes to
/// require is never asked for. What cannot be read off — which prompt maps to
/// which flag — is pinned by a test per entry that runs the built line.
class NewCommand extends Command<int> {
  NewCommand() {
    argParser.addOption('root', help: kRootHelp);
  }

  @override
  String get name => 'new';

  @override
  String get description =>
      'Interactive wizard — pick an artifact and answer prompts.';

  @override
  String get invocation => 'frx new';

  @override
  List<String> get aliases => ['i'];

  /// What the wizard offers, in menu order: each is `add-<entry>`.
  static const _entries = [
    'substate',
    'page',
    'action',
    'tabs',
    'model',
    'enum',
    'widget',
    'connector',
    'service',
    'retrofit',
    'theme-extension',
  ];

  static final _name = RegExp(r'^[A-Za-z][A-Za-z0-9 _-]*$');
  static const _nameHint = 'letters/digits/spaces/_/-, starting with a letter';

  @override
  Future<int> run() async {
    final root = argResults?['root'] as String?;
    final List<String> args;
    try {
      args = _build(FrxConfig.load(startDir: root), root);
    } on prompt.AbortException {
      console.out.writeln('\nAborted.');
      return exitUsage;
    }

    if (root != null) {
      args.addAll(['--root', root]);
    }

    console.out
      ..writeln()
      ..writeln('> frx ${args.join(' ')}')
      ..writeln();
    // Through the runner, which applies `.frxrc` to what it dispatches: the
    // echoed line is the one a user would type, and typed, it gets them too.
    return await runner!.run(args) ?? 0;
  }

  /// Prompts for one artifact and returns the argv for its command.
  List<String> _build(FrxConfig config, String? root) {
    final type = prompt.choose('What to scaffold', {
      for (final entry in _entries) entry: _target('add-$entry').description,
    });
    final command = _target('add-$type');

    final name = prompt.ask(
      'Name (any casing)',
      pattern: _name,
      hint: _nameHint,
    );

    final flags = switch (type) {
      'substate' => _kind(command, config).flags,
      'page' => [
        if (prompt.confirm('Public (reachable while logged out)?')) '--public',
      ],
      'action' => [
        '-s',
        prompt.ask(
          'Substate (its folder under redux)',
          pattern: _name,
          hint: _nameHint,
        ),
        ..._kind(command, config).flags,
        for (final m in prompt.askList(
          'Mixins, comma-separated '
          '(${ActionMixin.values.map((m) => m.name).join(', ')})',
        )) ...['-m', m],
      ],
      'tabs' => [
        for (final t in prompt.askList(
          'Tab pages, comma-separated (≥2)',
          min: 2,
          hint: 'e.g. home, profile',
        )) ...['-t', t],
      ],
      'model' => [
        for (final c in prompt.askList(
          'Union cases, comma-separated (empty = plain model)',
        )) ...['-c', c],
        if (prompt.confirm('With fromJson/toJson?')) '--serializable',
      ],
      'enum' => [
        for (final v in prompt.askList(
          'Values, comma-separated (≥1)',
          min: 1,
          hint: 'e.g. pending, done',
        )) ...['-v', v],
      ],
      'widget' => _widget(command, config, root),
      // connector, service, retrofit, theme-extension: the name is all.
      _ => const <String>[],
    };

    return [command.name, name, ...flags, ..._buildRunner(command, config)];
  }

  /// The scaffolder [name] registers as.
  Command<int> _target(String name) => runner!.commands[name]!;

  /// `-k <kind>`, chosen from [command]'s own `--kind` — its values and the
  /// help `--help` prints for each — with the kind itself for a caller that
  /// needs it.
  ///
  /// The default is listed first, so an empty answer takes it, and taking it
  /// leaves the flag off: the runner then applies what the project says, as
  /// it does for a line typed without one. The default shown is that one —
  /// `.frxrc`'s `substateKind` for `add-substate`, read off the same
  /// [FrxConfig.applyTo] the runner calls — so the menu's "1" is what runs.
  ({String kind, List<String> flags}) _kind(
    Command<int> command,
    FrxConfig config,
  ) {
    final option = command.argParser.options['kind']!;
    final help = option.allowedHelp!;
    final defaults = config.applyTo(
      const [],
      command.name,
      command.argParser.options,
    );
    final at = defaults.indexOf('--kind');
    final configured = at < 0 ? null : defaults[at + 1];
    final byDefault = help.containsKey(configured)
        ? configured!
        : option.defaultsTo as String;
    final kind = prompt.choose('Kind', {byDefault: help[byDefault]!, ...help});
    return (kind: kind, flags: kind == byDefault ? const [] : ['-k', kind]);
  }

  /// `add-widget`'s kind and folder. The folder is required, and the ones in
  /// use are what `list-widget-dirs` and completion offer; the kind comes first
  /// because it decides the folder a widget of it usually lives in.
  ///
  /// The answer is checked by [AddWidgetCommand.folderProblem], the rule the
  /// command itself applies, and asked again with its reason.
  List<String> _widget(Command<int> command, FrxConfig config, String? root) {
    final (:kind, :flags) = _kind(command, config);
    final widgetKind = WidgetKind.values.byName(kind);
    final repo = FrxWorkspace.locate(startDir: root);
    final inUse = repo.widgetDirs();
    while (true) {
      final dir = prompt.ask(
        'Folder under ui/lib'
        '${inUse.isEmpty ? '' : ' (in use: ${inUse.join(', ')})'}',
        def: widgetKind.homeDir,
      );
      final problem = AddWidgetCommand.folderProblem(dir, widgetKind, repo);
      if (problem == null) {
        return [...flags, '--dir', dir];
      }
      console.out.writeln('  (invalid — ${problem.replaceAll('\n', ' ')})');
    }
  }

  /// Asks whether to run codegen, when [command] can. Not when `.frxrc` has
  /// already turned it on: the project's default is the answer, and the
  /// runner adds `-b` to the built line as it would to one typed. Overruling
  /// the house style is a typed `--no-build-runner`, not a wizard question.
  List<String> _buildRunner(Command<int> command, FrxConfig config) {
    if (!command.argParser.options.containsKey('build-runner') ||
        (config.buildRunner ?? false)) {
      return const [];
    }
    return prompt.confirm('Run build_runner after?', def: true)
        ? ['-b']
        : const [];
  }
}
