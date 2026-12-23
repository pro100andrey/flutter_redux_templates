import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:test/test.dart';
import 'package:tools/src/ast/reducer_awaits.dart';

/// Which `return` of an async reducer hands back a state older than the
/// store's, read off the paths to it.
void main() {
  /// The stale returns of a reducer with this [body], as the source each is at.
  List<String> stale(
    String body, {
    String returns = 'Future<AppState?>',
    String beside = '',
  }) {
    final source =
        '''
class LoadAction extends Action {
  @override
  $returns reduce() async $body
  $beside
}
''';
    final unit = parseString(content: source).unit;
    String at(StaleReturn r) {
      final text = source.substring(r.offset).split(RegExp('[;,\n]')).first;
      return r.inside ? 'inside $text' : text;
    }

    return [for (final r in staleReturnsIn(unit)) at(r)];
  }

  group('no await behind the return', () {
    test('at all', () {
      expect(stale('=> state.copyWith(a: 1);'), ['state.copyWith(a: 1)']);
      expect(stale('{ return state.copyWith.log(a: 1); }'), hasLength(1));
      expect(stale('{ return state.copyWith.log.row(a: 1); }'), hasLength(1));
      expect(stale('{ return state; }'), ['state']);
    });

    test('on one path of several', () {
      expect(
        stale('''
{
  if (state.log.rows.isEmpty) {
    return state.copyWith(a: 1);
  }
  final rows = await load();
  return state.copyWith(rows: rows);
}'''),
        ['state.copyWith(a: 1)'],
      );
      // The `await` is in the arm not taken.
      expect(
        stale('{ if (cold) { await warm(); } return state.copyWith(a: 1); }'),
        hasLength(1),
      );
      expect(
        stale('{ for (final r in rows) { await save(r); } return state; }'),
        hasLength(1),
      );
      expect(stale('{ final a = cached ?? await load(); return state; }'), [
        'state',
      ]);
      expect(
        stale('{ try { await save(); } catch (_) {} return state; }'),
        hasLength(1),
        reason: 'the catch may run before the await has',
      );
      expect(
        stale('{ switch (k) { case 1: await save(); } return state; }'),
        hasLength(1),
      );
    });

    test('through a local or a method of the class', () {
      expect(
        stale('{ final next = state.copyWith(a: 1); return next; }'),
        ['next'],
      );
      expect(
        stale('=> _done();', beside: 'AppState _done() => state;'),
        ['_done()'],
      );
    });

    test('an await that belongs to a closure is not behind it', () {
      expect(
        stale('{ later(() async { await save(); }); return state; }'),
        hasLength(1),
      );
    });

    test('in any async method returning a future of the state', () {
      expect(
        stale('=> null;', beside: 'Future<AppState?> x() async => state;'),
        [
          'state',
        ],
      );
      expect(stale('=> state;', returns: 'FutureOr<AppState>'), ['state']);
    });
  });

  test('`state` read before an await in the same expression', () {
    expect(
      stale('{ return state.copyWith(rows: await load()); }'),
      ['inside state.copyWith(rows: await load())'],
    );
    expect(
      stale('{ await microtask; return state.copyWith(rows: await load()); }'),
      hasLength(1),
      reason: 'an await before does not make up for the one inside',
    );
  });

  group('nothing to say', () {
    test('an await on every path', () {
      expect(
        stale('{ await microtask; return state.copyWith(a: 1); }'),
        isEmpty,
      );
      expect(
        stale('{ final rows = await load(); return state.copyWith(a: 1); }'),
        isEmpty,
      );
      expect(
        stale('''
{
  if (await cached()) { return state; } else { await load(); }
  return state;
}'''),
        isEmpty,
      );
      expect(
        stale('''
{
  try { await load(); } on Object { rethrow; }
  return state;
}'''),
        isEmpty,
        reason: 'the catch does not come back',
      );
      expect(
        stale('{ await for (final r in rows) {} return state; }'),
        isEmpty,
      );
      expect(
        stale('{ do { await step(); } while (more); return state; }'),
        isEmpty,
      );
    });

    test('null, and what may be a future', () {
      expect(stale('{ return null; }'), isEmpty);
      expect(stale('=> _load();'), isEmpty);
      expect(
        stale('=> _load();', beside: 'Future<AppState> _load() => x();'),
        isEmpty,
      );
    });

    test('a reducer that is not async, or returns no state', () {
      expect(
        staleReturnsIn(
          parseString(
            content: 'class A { AppState reduce() => state.copyWith(a: 1); }',
          ).unit,
        ),
        isEmpty,
      );
      expect(stale('=> state;', returns: 'Future<int>'), isEmpty);
    });
  });
}
