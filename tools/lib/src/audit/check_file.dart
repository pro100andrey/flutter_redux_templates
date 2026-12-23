import 'package:path/path.dart' as p;

import '../ast/source_index.dart';
import '../workspace/frx_workspace.dart';
import 'checks/change_log.dart';
import 'checks/field_getters.dart';
import 'checks/routes.dart';
import 'checks/substates.dart';
import 'finding.dart';

/// What is broken in the wiring of the file at [path] — nothing for a file frx
/// wires nothing into.
///
/// The audit's own checks, only those that read this kind of file, and of what
/// they find only what is about this one: the rest of the project was as it is
/// before the file was touched. Codegen that has not run is left out. After a
/// hand edit it never has, and it is `build_runner`'s to say.
List<Finding> checkFile(FrxWorkspace repo, String path) => inSourceIndex(() {
  final file = p.canonicalize(path);
  bool at(String other) => file == p.canonicalize(other);
  bool within(String folder) => p.isWithin(p.canonicalize(folder), file);

  final redux = repo.businessRedux.path;
  final isState =
      within(redux) &&
      p.basename(p.dirname(file)) == 'models' &&
      p.basename(file).endsWith('_state.dart');
  final isFacade = at(repo.selectorsFile.path);

  final found = <Finding>[];
  if (isState || at(p.join(redux, 'app_state.dart'))) {
    checkSubstates(repo, found);
  }
  if (at(p.join(redux, 'store.dart'))) {
    checkChangeLog(repo, found);
  }
  if (within(repo.appConnectors.path) ||
      p.basename(file) == 'app_router.dart') {
    checkRoutesAndConnectors(repo, found);
  }
  return [
    if (isState || isFacade) ...fieldGetterFindings(repo, of: path),
    for (final finding in found)
      if (finding.fix is! BuildRunnerFix &&
          finding.file != null &&
          at(finding.file!))
        finding,
  ];
});
