import 'package:path/path.dart' as p;

import '../../ast/positions.dart';
import '../../ast/source_index.dart';
import '../../model/placement.dart';
import '../../redux/getter_gaps.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';
import 'placement.dart';

/// Every field of a state has a getter on the facade, and every getter a field.
void checkFieldGetters(FrxWorkspace repo, List<Finding> into) =>
    into.addAll(fieldGetterFindings(repo));

/// What [checkFieldGetters] reports — all of it, or with [of] what concerns
/// that one file: a state file's own slice, and for the facade every one.
///
/// **A field with no getter is a warning, and silenceable.** It compiles, and
/// `add-field --no-selector` makes one on purpose. A getter with no field does
/// not compile, so there is no project that means it, and it is an error.
List<Finding> fieldGetterFindings(FrxWorkspace repo, {String? of}) {
  final facade = repo.selectorsFile.path;
  final wholeFacade =
      of == null || p.canonicalize(of) == p.canonicalize(facade);
  final gaps = getterGapsIn(repo, stateFile: wholeFacade ? null : of);

  const rule = PlacementRule.fieldWithoutGetter;
  return [
    for (final gap in gaps.getters)
      Finding.error(
        '${_nameOf(gap)} reads `${gap.slice.name.camel}.${gap.field}`, and '
        '${gap.slice.stateType} has no such field. '
        '${_remedyFor(gap)}',
        file: facade,
        at: positionIn(sourceIndex.unitFor(repo.selectorsFile), gap.offset),
      ),
    if (!silencedIn(repo).contains(rule))
      for (final gap in gaps.fields)
        Finding.warn(
          '${gap.slice.stateType}.${gap.field} has no getter in '
          '${gap.slice.selectorType}, so no connector or reducer reaches it '
          'through the facade. Add one: `frx add-selector '
          '${gap.slice.name.snake} ${gap.field} --type ${_quoted(gap.type)}`.',
          file: gap.stateFile.path,
          rule: rule.id,
          at: positionIn(sourceIndex.unitFor(gap.stateFile), gap.offset),
        ),
  ];
}

String _nameOf(GetterWithoutField gap) => switch ((gap.owner, gap.member)) {
  (final owner?, final member?) => '$owner.$member',
  (_, final member?) => member,
  _ => 'The facade',
};

String _remedyFor(GetterWithoutField gap) {
  final back =
      '`frx add-field ${gap.slice.name.snake} ${gap.field}:<type>` puts the '
      'field back';
  return gap.owner == null || gap.member == null
      ? '$back; otherwise take the read out.'
      : '`frx remove ${gap.owner}.${gap.member} --kind selector --apply` takes '
            'it out; $back.';
}

/// [type] as one shell word: `String?` and `IList<int>` are a glob and a
/// redirection to the shell the line is pasted into.
String _quoted(String type) =>
    RegExp(r'^\w+$').hasMatch(type) ? type : "'$type'";
