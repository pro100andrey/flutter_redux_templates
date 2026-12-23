/// The VS Code extension's verbs: into a profile, out of it, and which profile
/// holds what.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:xtask/xtask.dart';

import 'support.dart';

/// The options a person passes after `--`: `--profile <name>`, `--code <exe>`,
/// `--names`. `$PROFILE` and `$CODE` stand in for the first two, as they did
/// for make — set the profile once and forget it.
final class Options {
  Options._(this.profile, this.code, this.names);

  factory Options.of(VerbContext context) {
    var profile = context.env['PROFILE'];
    var code = context.env['CODE'];
    var names = false;
    final args = context.args;
    for (var i = 0; i < args.length; i++) {
      switch (args[i]) {
        case '--profile' when i + 1 < args.length:
          profile = args[++i];
        case '--code' when i + 1 < args.length:
          code = args[++i];
        case '--names':
          names = true;
        case final other:
          throw ArgumentError('unknown argument `$other`');
      }
    }
    return Options._(
      profile == null || profile.isEmpty ? null : profile,
      code == null || code.isEmpty ? 'code' : code,
      names,
    );
  }

  /// The VS Code profile, or null for the Default one.
  final String? profile;

  /// The `code` executable.
  final String code;

  final bool names;

  /// `--profile <name>` for `code`, when there is one.
  List<String> get profileArgs => switch (profile) {
    final name? => ['--profile', name],
    null => const [],
  };
}

String _version(VerbContext context) {
  try {
    final manifest = jsonDecode(
      File(p.join(p.join(context.root, 'tools', 'vscode'), 'package.json'))
          .readAsStringSync(),
    ) as Map<String, Object?>;
    return manifest['version'] as String? ?? '?';
  } on Object {
    return '?';
  }
}

String _vsix(VerbContext context) => 'frx-${_version(context)}.vsix';

/// Where VS Code keeps the user's profiles on this platform.
String? get userDir {
  final env = Platform.environment;
  if (Platform.isMacOS) {
    return p.join(
      env['HOME']!,
      'Library',
      'Application Support',
      'Code',
      'User',
    );
  }
  if (Platform.isLinux) {
    final config = env['XDG_CONFIG_HOME'] ?? p.join(env['HOME']!, '.config');
    return p.join(config, 'Code', 'User');
  }
  if (Platform.isWindows) {
    final appData = env['APPDATA'];
    return appData == null ? null : p.join(appData, 'Code', 'User');
  }
  return null;
}

/// The profile names. The Default profile is implicit — it has no entry in
/// storage.json.
List<String> profileNames() {
  final names = ['Default'];
  final dir = userDir;
  if (dir == null) {
    return names;
  }
  final storage = File(p.join(dir, 'globalStorage', 'storage.json'));
  if (!storage.existsSync()) {
    return names;
  }
  try {
    final data = jsonDecode(storage.readAsStringSync()) as Map<String, Object?>;
    for (final profile
        in data['userDataProfiles'] as List<Object?>? ?? const []) {
      final name = (profile as Map<String, Object?>?)?['name'] as String?;
      if (name != null && name.isNotEmpty) {
        names.add(name);
      }
    }
  } on Object {
    // Unreadable storage: the Default profile is still a fact.
  }
  return names;
}

/// Installs the built VSIX into the profile — `ext` after packaging it,
/// `ext-install` as it stands.
Future<int> installExt(VerbContext context) async {
  final options = Options.of(context);
  final profile = options.profile;
  if (profile != null) {
    final known = profileNames();
    if (!known.contains(profile)) {
      context.log(
        'No VSCode profile named "$profile". Known:\n'
        '${known.map((n) => '  $n').join('\n')}',
      );
      return ExitCode.taskFailed;
    }
  }
  final vsix = _vsix(context);
  if (!File(p.join(p.join(context.root, 'tools', 'vscode'), vsix))
      .existsSync()) {
    context.log("missing vscode/$vsix — run 'package'");
    return ExitCode.taskFailed;
  }
  if (profile == null) {
    context.log(
      "⚠ --profile is unset — installing into VSCode's Default profile. "
      "'profiles' shows the others.",
    );
  }
  // `--force` because the version rarely changes between local builds, and
  // without it VSCode declines to reinstall the same version.
  final installed = await context.run([
    options.code,
    ...options.profileArgs,
    '--install-extension',
    vsix,
    '--force',
  ]);
  if (installed != ExitCode.success) {
    return installed;
  }
  final where = profile == null ? 'the Default profile' : 'profile "$profile"';
  context.log("✓ installed into $where — now run 'Developer: Reload Window'");
  return ExitCode.success;
}

/// The profiles on this machine, each with the frx build it holds.
Future<int> profiles(VerbContext context) async {
  final options = Options.of(context);
  final all = profileNames();
  if (options.names) {
    all.forEach(context.log);
    return ExitCode.success;
  }
  if (await outputOf(context, [options.code, '--version']) == null) {
    context.log(
      'the `${options.code}` command is not on PATH.\n'
      '  In VSCode: Command Palette → '
      "'Shell Command: Install code command in PATH'.",
    );
    return ExitCode.missingTool;
  }
  context
    ..log('${'PROFILE'.padRight(16)}  frx')
    ..log('${'-' * 16}  ${'-' * 16}');
  for (final name in all) {
    final listed = await outputOf(context, [
      options.code,
      if (name != 'Default') ...['--profile', name],
      '--list-extensions',
      '--show-versions',
    ]);
    final installed = (listed ?? '')
        .split('\n')
        .where((l) => l.toLowerCase().contains('frx'))
        .join(', ');
    context.log('${name.padRight(16)}  ${installed.isEmpty ? '—' : installed}');
  }
  return ExitCode.success;
}

/// Removes both. Neither step's failure stops the other: an extension that was
/// never installed, or a binary that was, is not a reason to leave the other
/// one in place — which is why this is a verb and not two `run:` bodies.
Future<int> uninstall(VerbContext context) async {
  final options = Options.of(context);
  await context.run([
    options.code,
    ...options.profileArgs,
    '--uninstall-extension',
    'pro100dev.frx',
  ]);
  await context.run(['dart', 'uninstall', 'tools'], workingDirectory: 'tools');
  return ExitCode.success;
}
