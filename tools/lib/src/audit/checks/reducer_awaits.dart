import '../../ast/positions.dart';
import '../../ast/reducer_awaits.dart';
import '../../ast/source_index.dart';
import '../../model/placement.dart';
import '../../util/text_search.dart';
import '../../workspace/frx_workspace.dart';
import '../finding.dart';
import 'placement.dart';

/// An async reducer that returns a state older than the store's.
///
/// What the code *does*, like `action-mixin-order`, and here for its reason:
/// the analyzer has no opinion about it, async_redux cannot see it, no test
/// fails, and somebody's write is gone. See [staleReturnsIn].
///
/// A warning, and silenceable: which paths can be taken is read off the text,
/// and one that never is — an `if` whose other arm is impossible — is reported
/// too. The remedy costs that one a microtask.
void checkReducerAwaits(FrxWorkspace repo, List<Finding> into) {
  const rule = PlacementRule.staleReducerState;
  if (silencedIn(repo).contains(rule)) {
    return;
  }
  for (final lib in [repo.businessLib, repo.appLib]) {
    for (final file in sourceIndex.filesUnder(lib)) {
      final unit = sourceIndex.unitIf(
        file,
        (source) =>
            holdsWord(source, 'async') &&
            (holdsWord(source, 'Future<AppState') ||
                holdsWord(source, 'FutureOr<AppState')),
      );
      if (unit == null) {
        continue;
      }
      for (final stale in staleReturnsIn(unit)) {
        final what = '${stale.owner}.${stale.method}()';
        into.add(
          Finding.warn(
            stale.inside
                ? '${repo.rel(file.path)} — $what reads `state` and then '
                      'awaits inside the same expression, so whatever another '
                      'action writes meanwhile is put back. Await into a local '
                      'first, and read `state` after.'
                : '${repo.rel(file.path)} — $what returns a state on a path '
                      'with no `await` before it. async_redux applies that one '
                      'a microtask late, over whatever another action wrote in '
                      'between. Start the reducer with `await microtask;`, or '
                      'drop `async` if it awaits nothing.',
            file: file.path,
            rule: rule.id,
            at: positionIn(unit, stale.offset),
          ),
        );
      }
    }
  }
}
