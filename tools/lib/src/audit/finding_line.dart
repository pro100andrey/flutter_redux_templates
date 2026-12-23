import '../workspace/frx_workspace.dart';
import 'finding.dart';

/// [finding] as one line of a report on [repo].
///
/// With the line of the file, when the finding is about one: the message names
/// the file already, and a reader with a terminal that links `path:line` gets a
/// jump instead of a search.
String findingLine(FrxWorkspace repo, Finding finding) {
  final mark = finding.severity == Severity.error ? '✗' : '⚠';
  final at = finding.line == null
      ? ''
      : '  (${repo.rel(finding.file!)}:${finding.line}'
            '${finding.column == null ? '' : ':${finding.column}'})';
  return '  $mark ${finding.message}$at';
}
