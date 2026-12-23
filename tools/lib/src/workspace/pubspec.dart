/// What frx reads out of a `pubspec.yaml` on disk about a package's
/// dependencies.
///
/// Each caller says which sections it means, and which failures it swallows.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// The parsed pubspec in [dir], or null when there is none or it is not a map.
///
/// Throws when the file cannot be read or parsed.
YamlMap? pubspecIn(Directory dir) {
  final pubspec = File(p.join(dir.path, 'pubspec.yaml'));
  if (!pubspec.existsSync()) {
    return null;
  }
  final Object? doc = loadYaml(pubspec.readAsStringSync());
  return doc is YamlMap ? doc : null;
}

/// The package names [pubspec] declares under [sections].
Set<String> dependencyNames(YamlMap? pubspec, List<String> sections) => {
  for (final section in sections)
    if (pubspec?[section] case final YamlMap deps)
      for (final name in deps.keys)
        if (name is String) name,
};

/// The package roots [pubspec], read from [root], names by `path:` under
/// [sections], normalised.
Iterable<String> pathDependencies(
  String root,
  YamlMap? pubspec,
  List<String> sections,
) sync* {
  for (final section in sections) {
    if (pubspec?[section] case final YamlMap entries) {
      for (final spec in entries.values) {
        if (spec case {'path': final String path}) {
          yield p.normalize(p.join(root, path));
        }
      }
    }
  }
}
