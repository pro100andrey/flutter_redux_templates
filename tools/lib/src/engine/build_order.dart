/// The codegen owed after a write: one build per package, dependencies first,
/// and what the builds came to.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import '../util/console.dart';
import '../workspace/pubspec.dart';
import 'build_step.dart';
import 'write_report.dart';

/// What the codegen after a write came to: the report its result carries,
/// and the exit code the run ends on.
typedef BuildOutcome = ({BuildReport build, int code});

/// One step per package — two substates in `business` are one build, not
/// two — with each package after the ones it depends on.
///
/// A package's codegen reads the packages it depends on, so `app` built
/// before `business` reads a `business` whose generated parts are not there
/// yet. The order the steps were asked in is the order a batch's author
/// thought of them in, and says nothing about that; the pubspecs' `path:`
/// dependencies do. Packages that do not depend on each other keep that
/// order.
List<BuildStep> _byPackage(List<BuildStep> steps) {
  final byPackage = <String, BuildStep>{};
  for (final step in steps) {
    byPackage.putIfAbsent(
      p.normalize(p.absolute(step.packageRoot)),
      () => step,
    );
  }
  final ordered = <String>[];
  final entered = <String>{};
  void visit(String root) {
    // Entered once: a cycle between pubspecs is pub's to report, not a
    // reason to recurse for ever.
    if (!entered.add(root)) {
      return;
    }
    for (final dependency in _pathDependenciesOf(root)) {
      if (byPackage.containsKey(dependency)) {
        visit(dependency);
      }
    }
    ordered.add(root);
  }

  byPackage.keys.forEach(visit);
  return [for (final root in ordered) byPackage[root]!];
}

/// The package roots [root]'s pubspec depends on by `path:`, normalised.
Iterable<String> _pathDependenciesOf(String root) {
  final YamlMap? pubspec;
  try {
    pubspec = pubspecIn(Directory(root));
  } on Object {
    // A pubspec frx cannot read: nothing to order by, and the build that
    // follows says what is wrong with it better than this could.
    return const [];
  }
  return pathDependencies(root, pubspec, const [
    'dependencies',
    'dev_dependencies',
  ]);
}

/// [steps] as a planned result, so a plan and its outcome are one shape.
///
/// `package` and `command` name the first package's step — the human report
/// lists every one.
BuildReport? plannedBuilds(List<BuildStep> steps) {
  final first = _byPackage(steps).firstOrNull;
  return first == null ? null : plannedBuild(first);
}

/// Runs every package's build once, in dependency order, and reports what
/// they did with the exit code of the first that failed.
///
/// A failure does not stop the rest. The write landed either way, and a
/// package whose build was never attempted is one more thing to find out
/// alone: `business` left unbuilt behind a failing `app` was a missing
/// `cart_state.freezed.dart` that nothing mentioned. With more than one
/// package, each one's outcome is said, so a failure in one is not read as
/// all.
///
/// A failure is said here, on stderr in both modes, because this is where
/// the one fact a failed build's own message cannot know is known: the write
/// before it landed.
Future<BuildOutcome?> runBuilds(
  List<BuildStep> steps, {
  required bool enabled,
  required bool report,
}) async {
  final byPackage = _byPackage(steps);
  if (byPackage.isEmpty) {
    return null;
  }
  // `ran` and `handedToWatch` are aggregated rather than taken from the first
  // package, because they are the load-bearing fields: reporting the first
  // package's outcome would say nothing was handed to a watch while another
  // package's build had been. `package` and `command` name the first.
  var ran = false;
  var handedToWatch = false;
  int? watchPid;
  var code = 0;
  String? error;
  final outcomes = <String>[];
  for (final step in byPackage) {
    final built = await runBuild(step, enabled: enabled, report: report);
    ran |= built.ran;
    handedToWatch |= built.handedToWatch;
    watchPid ??= built.watchPid;
    final package = p.basename(step.packageRoot);
    if (built.error case final failed?) {
      if (error == null) {
        code = built.code;
        error = failed;
      }
      outcomes.add('✗ build failed in $package (exit ${built.code})');
      console.err
        ..writeln('✗ $failed.')
        ..writeln(
          '  The files are written; the build is what did not happen. '
          '${built.ran ? 'Once the error above is fixed' : 'With dart on PATH'}'
          ', run:',
        )
        ..writeln('    ${buildCommandLine(step)}');
    } else if (built.ran) {
      outcomes.add('✓ built $package');
    }
  }
  if (report && enabled && byPackage.length > 1 && outcomes.isNotEmpty) {
    console.out
      ..writeln()
      ..writeln(outcomes.join('\n'));
  }
  return (
    build: (
      package: byPackage.first.packageRoot,
      command: buildCommandLine(byPackage.first),
      ran: ran,
      handedToWatch: handedToWatch,
      watchPid: watchPid,
      failed: error != null,
      error: error,
    ),
    code: code,
  );
}
