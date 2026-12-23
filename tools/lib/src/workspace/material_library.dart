import 'dart:io';

import 'pubspec.dart';

/// The Material library a generated file imports.
enum MaterialLibrary {
  /// The package Material moved to.
  standalone('package:material_ui/material_ui.dart'),

  /// Flutter's own copy, deprecated since 3.47.
  flutter('package:flutter/material.dart');

  const MaterialLibrary(this.uri);

  final String uri;

  /// What a file in [package] can import: `material_ui` where the pubspec
  /// declares it, and Flutter's copy in a project that has not moved yet.
  static MaterialLibrary of(Directory package) =>
      dependencyNames(pubspecIn(package), const [
        'dependencies',
      ]).contains('material_ui')
      ? standalone
      : flutter;
}
