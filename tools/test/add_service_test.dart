import 'package:test/test.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `add-service` strips a trailing `Service` from the name — `Sync` and
/// `SyncService` are one artifact — and strips it once.
void main() {
  late Fixture fx;
  setUp(() => fx = Fixture.create());
  tearDown(() => fx.dispose());

  test('the files are where the classes and the import say', () async {
    // Stripped once for the classes and again for the paths, a name ending in
    // `service_service` wrote `sync/sync.dart` beside a dispatcher importing
    // `sync_service.dart`.
    final r = await runInProcess(fx, [
      'add-service',
      'sync_service_service',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);

    const dir = 'business/lib/redux/services/sync_service';
    expect(fx.read('$dir/sync_service.dart'), contains('SyncServiceService'));
    expect(
      fx.read('$dir/sync_service_dispatcher.dart'),
      contains("import 'sync_service.dart';"),
    );
  });

  test('a plain name and its Service spelling are one artifact', () async {
    final r = await runInProcess(fx, [
      'add-service',
      'SyncService',
      '--no-format',
    ]);
    expect(r.exitCode, 0, reason: r.stderr);
    expect(
      fx.read('business/lib/redux/services/sync/sync.dart'),
      contains('SyncService'),
    );
  });
}
