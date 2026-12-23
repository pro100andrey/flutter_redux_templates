import 'dart:io';

import 'package:path/path.dart' as p;

/// `tools/` — the package under test, and the directory `dart test` runs in.
///
/// Read once and made absolute, so a test that joins onto it or hands it to a
/// command is not holding a path relative to a cwd.
final String toolsRoot = Directory.current.absolute.path;

/// The monorepo root, one level above [toolsRoot]: where the template, the
/// skills tree and the Flutter packages' own `package_config.json` live.
final String repoRoot = p.dirname(toolsRoot);
