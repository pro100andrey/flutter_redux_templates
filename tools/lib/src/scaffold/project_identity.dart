/// Whether a name and an `--org` can name a new project: the package names and
/// platform identifiers `create` derives from them have to be accepted.
library;

import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../util/dart_names.dart';

/// A Dart package name — and the stem every platform identifier derives from.
final projectNamePattern = RegExp(r'^[a-z][a-z0-9_]*$');

/// One segment of `--org`. Narrower than either platform alone, because
/// every segment lands in both: the Android application id and the Kotlin
/// package refuse `-`, and an Apple bundle identifier refuses `_`.
final _orgSegment = RegExp(r'^[A-Za-z][A-Za-z0-9]*$');

/// Why [name] would break the project it names, or null when it would not.
///
/// The shape check of [projectNamePattern] is pub's; these are the ones it
/// cannot make, each of which `flutter pub get` or a platform build would
/// reject:
///
/// * the name of a **package the template carries** — the root pubspec is a
///   workspace whose members are `business`, `app`, `ui` …, and "Workspace
///   members must have unique names";
/// * the name of a **dependency** they declare (`flutter`, `async_redux`) —
///   a package cannot depend on itself;
/// * a **keyword** — the name is the last segment of the Android
///   application id and the Kotlin/Java package, so `class` wrote
///   `com.example.class`, which no Android build accepts.
///
/// Read off the template's own pubspecs rather than listed, so a package
/// the template gains is refused the day it ships.
String? projectNameProblem(String name, Map<String, List<int>> template) {
  if (DartNames.problem(name) case final problem?) {
    return problem;
  }
  if (_platformKeyword(name) case final language?) {
    return '"$name" is a $language keyword, and the Android application id '
        'ends in it';
  }

  // Package names first: `business` is both a member and a dependency of
  // `app`, and the member is the answer that says what is wrong.
  final members = <String, String>{};
  final dependencies = <String, String>{};
  for (final MapEntry(key: path, value: content) in template.entries) {
    if (p.posix.basename(path) != 'pubspec.yaml') {
      continue;
    }
    final Object? doc;
    try {
      doc = loadYaml(utf8.decode(content));
    } on Object {
      continue; // a templated pubspec that is not YAML until rendered
    }
    if (doc is! YamlMap) {
      continue;
    }

    if (doc['name'] case final String member) {
      members[member] = p.posix.dirname(path);
    }
    for (final section in const [
      'dependencies',
      'dev_dependencies',
      'dependency_overrides',
    ]) {
      if (doc[section] case final YamlMap deps) {
        for (final dep in deps.keys.whereType<String>()) {
          dependencies[dep] ??= path;
        }
      }
    }
  }

  if (members[name] case final dir?) {
    return 'the template already has a package called "$name" ($dir/), and '
        'workspace members need unique names';
  }
  if (dependencies[name] case final pubspec?) {
    return 'the template depends on a package called "$name" ($pubspec), '
        'and a package cannot depend on itself';
  }
  return null;
}

/// Why [org] would break the identifiers it prefixes, or null when it would
/// not.
///
/// Each segment is held to what the name is held to as the last one — they
/// are segments of the same Android application id and Kotlin package — and
/// to the Apple bundle identifier besides. Dart's own words are not asked
/// about: the org is never written into Dart.
String? orgProblem(String org) {
  for (final segment in org.split('.')) {
    if (segment.isEmpty) {
      return 'it has an empty segment';
    }
    if (!_orgSegment.hasMatch(segment)) {
      return '"$segment" must be letters and digits, starting with a letter '
          '— Android refuses "-" and Apple refuses "_"';
    }
    if (_platformKeyword(segment) case final language?) {
      return '"$segment" is a $language keyword';
    }
  }
  return null;
}

/// The language that reserves [word] as a package segment, or null.
String? _platformKeyword(String word) => _javaKeywords.contains(word)
    ? 'Java'
    : _kotlinKeywords.contains(word)
    ? 'Kotlin'
    : null;

/// Java's reserved words and literals — no Android package segment may be
/// one.
const _javaKeywords = {
  'abstract',
  'assert',
  'boolean',
  'break',
  'byte',
  'case',
  'catch',
  'char',
  'class',
  'const',
  'continue',
  'default',
  'do',
  'double',
  'else',
  'enum',
  'extends',
  'false',
  'final',
  'finally',
  'float',
  'for',
  'goto',
  'if',
  'implements',
  'import',
  'instanceof',
  'int',
  'interface',
  'long',
  'native',
  'new',
  'null',
  'package',
  'private',
  'protected',
  'public',
  'return',
  'short',
  'static',
  'strictfp',
  'super',
  'switch',
  'synchronized',
  'this',
  'throw',
  'throws',
  'transient',
  'true',
  'try',
  'void',
  'volatile',
  'while',
};

/// Kotlin's hard keywords. `MainActivity.kt` declares its package plainly,
/// and a plain `package` declaration cannot name one.
const _kotlinKeywords = {
  'as',
  'break',
  'class',
  'continue',
  'do',
  'else',
  'false',
  'for',
  'fun',
  'if',
  'in',
  'interface',
  'is',
  'null',
  'object',
  'package',
  'return',
  'super',
  'this',
  'throw',
  'true',
  'try',
  'typealias',
  'typeof',
  'val',
  'var',
  'when',
  'while',
};
