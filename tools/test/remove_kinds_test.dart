import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/model/removable_artifact.dart';
import 'package:tools/src/util/casing.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/fixture.dart';
import 'support/in_process.dart';

/// `remove` for the kinds that wire nothing central.
///
/// Each is scaffolded by its real `add-*` and removed again, because the
/// property under test is that removal takes the whole *set* the scaffolder
/// wrote. That is the difference from `rm`, which the traced runs reached for
/// sixty-odd times across six builds: `rm` deletes the path it is handed, and
/// the halves it leaves — a model's `.freezed.dart`, a service's dispatcher —
/// are what stops the package compiling.
///
/// What is under test is which files come and go, never their layout, so the
/// fixture turns `dart format` off for every write here.
void main() {
  final fx = useFixture(format: false);

  Future<void> ok(List<String> args) async {
    final res = await runInProcess(fx, args);
    expect(res.exitCode, 0, reason: '${args.join(' ')}\n${res.stderr}');
  }

  test('a widget round-trips through the name that created it', () async {
    // `-k view` adds no suffix, so this is the plain case; the suffixed kinds
    // are what `placement_test.dart` walks.
    await ok(['add-widget', 'TaskTile', '--dir', 'tiles']);
    expect(fx.file('ui/lib/tiles/task_tile.dart').existsSync(), isTrue);

    await ok(['remove', 'TaskTile', '--kind', 'widget', '--apply']);
    expect(fx.file('ui/lib/tiles/task_tile.dart').existsSync(), isFalse);
  });

  test('a widget named with a one-letter word keeps it, both ways', () async {
    // The class read back off the file has to be the class in the file:
    // `x_axis_label.dart` holds `XAxisLabel`, where a file named by re-parsing
    // the Pascal class (`xaxis_label.dart`) read back as `XaxisLabel`.
    final add = await runInProcess(fx, [
      'add-widget',
      'x_axis_label',
      '--dir',
      'tiles',
    ]);
    expect(add.exitCode, 0, reason: add.stderr);
    expect(
      fx.read('ui/lib/tiles/x_axis_label.dart'),
      contains('class XAxisLabel extends StatelessWidget'),
    );

    final remove = await runInProcess(fx, [
      'remove',
      'x_axis_label',
      '--kind',
      'widget',
    ]);
    expect(remove.exitCode, 0, reason: remove.stderr);
    expect(remove.stdout, contains('Remove widget "XAxisLabel"'));
  });

  test('a model goes with its generated siblings', () async {
    await ok(['add-model', 'Task']);
    // build_runner does not run in a fixture, so stand its output in: the
    // property is that a `part of` sibling is not left behind, and what wrote
    // it does not matter.
    fx.file('models/lib/task.freezed.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync("part of 'task.dart';\n");
    fx
        .file('models/lib/task.g.dart')
        .writeAsStringSync("part of 'task.dart';\n");

    await ok(['remove', 'Task', '--kind', 'model', '--apply']);
    expect(fx.file('models/lib/task.dart').existsSync(), isFalse);
    expect(
      fx.file('models/lib/task.freezed.dart').existsSync(),
      isFalse,
      reason:
          'a stranded freezed part is `part of` a file that no longer exists',
    );
    expect(fx.file('models/lib/task.g.dart').existsSync(), isFalse);
  });

  test('a model deletion takes only its own siblings', () async {
    // `task.dart` and `task_list.dart` share a prefix; matching on the prefix
    // rather than on the stem would take the neighbour's generated files too.
    await ok(['add-model', 'Task']);
    await ok(['add-model', 'TaskList']);
    fx.file('models/lib/task_list.freezed.dart')
      ..createSync(recursive: true)
      ..writeAsStringSync("part of 'task_list.dart';\n");

    await ok(['remove', 'Task', '--kind', 'model', '--apply']);
    expect(fx.file('models/lib/task_list.dart').existsSync(), isTrue);
    expect(
      fx.file('models/lib/task_list.freezed.dart').existsSync(),
      isTrue,
      reason: 'a neighbour that merely shares a prefix must survive',
    );
  });

  test('a service goes with its dispatcher', () async {
    await ok(['add-service', 'Sync']);
    final dir = Directory(fx.path('business/lib/redux/services/sync'));
    expect(dir.listSync().whereType<File>(), hasLength(2));

    await ok(['remove', 'Sync', '--kind', 'service', '--apply']);
    expect(dir.existsSync(), isFalse);
  });

  test(
    'an action is found under its substate without being told which',
    () async {
      await ok([
        'add-action',
        'ArchiveTask',
        '--state',
        'log_in',
      ]);
      final file = fx.file(
        'business/lib/redux/log_in/actions/archive_task_action.dart',
      );
      expect(file.existsSync(), isTrue);

      // No --kind: auto-detection has to reach the file kinds, or the reflex
      // this command exists to replace (`rm`) is the only thing left.
      await ok(['remove', 'ArchiveTask', '--apply']);
      expect(file.existsSync(), isFalse);
    },
  );

  test(
    'a waiting action takes its isWaiting getter and import with it',
    () async {
      // The one thing an action's `add-*` wires: `-k waiting` puts a getter
      // keyed on the action's type into the facade, with the import the type
      // needs. A removal that deleted the file and left both behind left
      // `selectors.dart` naming a type that was gone — frx's own wiring, broken
      // by frx's own command, with a note to go run the audit.
      await ok([
        'add-action',
        'SaveProfile',
        '--state',
        'log_in',
        '-k',
        'waiting',
      ]);
      final facade = fx.file('business/lib/redux/selectors.dart');
      expect(facade.readAsStringSync(), contains('SaveProfileAction'));

      final preview = await runInProcess(fx, ['remove', 'SaveProfile']);
      expect(preview.exitCode, 0, reason: preview.stderr);
      expect(preview.stdout, contains('SelectLogIn.isWaiting'));
      expect(
        facade.readAsStringSync(),
        contains('SaveProfileAction'),
        reason: 'a preview writes nothing',
      );

      await ok(['remove', 'SaveProfile', '--apply']);
      final after = facade.readAsStringSync();
      expect(after, isNot(contains('SaveProfileAction')));
      expect(
        after,
        isNot(contains('save_profile_action.dart')),
        reason: 'the import went with it',
      );
      expect(
        fx
            .file('business/lib/redux/log_in/actions/save_profile_action.dart')
            .existsSync(),
        isFalse,
      );
    },
  );

  test('a getter another facade member reads is kept and named', () async {
    await ok([
      'add-action',
      'SaveProfile',
      '--state',
      'log_in',
      '-k',
      'waiting',
    ]);
    // A sibling written by hand, as the facade allows.
    final facade = fx.file('business/lib/redux/selectors.dart');
    const getter =
        'bool get isWaiting => '
        '_state.wait.isWaitingForType<SaveProfileAction>();';
    facade.writeAsStringSync(
      facade.readAsStringSync().replaceFirst(
        getter,
        '$getter\n  bool get isBusyHere => isWaiting;',
      ),
    );

    final res = await runInProcess(fx, ['remove', 'SaveProfile', '--apply']);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('left in place'));
    expect(
      facade.readAsStringSync(),
      contains('isWaitingForType<SaveProfileAction>'),
      reason: "the reader is somebody's own code; the getter it reads stays",
    );
    expect(
      fx
          .file('business/lib/redux/log_in/actions/save_profile_action.dart')
          .existsSync(),
      isFalse,
      reason: 'the action was what was asked for',
    );
  });

  test('a getter kept beside one removed is still named', () async {
    // The note went out only when the facade was left unchanged, so a kept
    // getter disappeared from the plan the moment another one went.
    await ok([
      'add-action',
      'SaveProfile',
      '--state',
      'log_in',
      '-k',
      'waiting',
    ]);
    final facade = fx.file('business/lib/redux/selectors.dart');
    facade.writeAsStringSync(
      facade.readAsStringSync().replaceFirst(
        'bool get isConnected',
        'bool get isSaving => '
            '_state.wait.isWaitingForType<SaveProfileAction>();\n'
            '  bool get busy => isSaving;\n'
            '  bool get isConnected',
      ),
    );

    final res = await runInProcess(fx, ['remove', 'SaveProfile']);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(res.stdout, contains('- SelectLogIn.isWaiting'));
    expect(
      res.stdout,
      contains('SelectConnectivity.isSaving kept — another member'),
    );
  });

  test(
    "a waiting getter is the action's only when the facade imports it",
    () async {
      // Two slices, each with a `LoadAction`; only log-in's waits. Removing
      // connectivity's took log-in's `isWaiting` and its import.
      await ok(['add-action', 'Load', '--state', 'log_in', '-k', 'waiting']);
      await ok(['add-action', 'Load', '--state', 'connectivity']);
      final facade = fx.file('business/lib/redux/selectors.dart');
      final before = facade.readAsStringSync();

      await ok([
        'remove',
        'Load',
        '--kind',
        'action',
        '--state',
        'connectivity',
        '--apply',
      ]);
      expect(facade.readAsStringSync(), before);
      expect(
        fx
            .file('business/lib/redux/connectivity/actions/load_action.dart')
            .existsSync(),
        isFalse,
      );
    },
  );

  test('--state is the substate as add-action spells it', () async {
    await ok(['add-action', 'Archive', '--state', 'logIn']);
    await ok([
      'remove',
      'Archive',
      '--kind',
      'action',
      '--state',
      'logIn',
      '--apply',
    ]);
    expect(
      fx
          .file('business/lib/redux/log_in/actions/archive_action.dart')
          .existsSync(),
      isFalse,
    );
  });

  test('a miss names the file the resolver looked for', () async {
    final action = await runInProcess(fx, [
      'remove',
      'ArchiveTaskAction',
      '--kind',
      'action',
    ]);
    expect(action.exitCode, 70);
    expect(action.stderr, contains('looked for archive_task_action.dart'));

    final connector = await runInProcess(fx, [
      'remove',
      'TaskConnector',
      '--kind',
      'connector',
    ]);
    expect(connector.exitCode, 70);
    expect(connector.stderr, contains('task_connector.dart does not exist'));
    expect(connector.stderr, isNot(contains('connector_connector')));
  });

  test('one action name under two substates is refused, not guessed', () async {
    for (final s in const ['log_in', 'connectivity']) {
      await ok(['add-action', 'Reset', '--state', s]);
    }

    final res = await runInProcess(fx, ['remove', 'Reset', '--apply']);
    expect(res.exitCode, 64, reason: res.stderr);
    // The reason is the last line — what the editor shows — and no usage
    // text follows it: the command line was right, the name was not.
    expect(res.stderr.trim().split('\n').last, contains('--state'));
    expect(res.stderr, isNot(contains('frx help')));
    expect(
      fx
          .file('business/lib/redux/log_in/actions/reset_action.dart')
          .existsSync(),
      isTrue,
      reason: 'a refused removal must not have deleted either candidate',
    );

    await ok(['remove', 'Reset', '--state', 'log_in', '--apply']);
    expect(
      fx
          .file('business/lib/redux/log_in/actions/reset_action.dart')
          .existsSync(),
      isFalse,
    );
    expect(
      fx
          .file('business/lib/redux/connectivity/actions/reset_action.dart')
          .existsSync(),
      isTrue,
    );
  });

  test("a page's connector is not removable on its own", () async {
    // The fixture ships `home_page_connector.dart` for the wired `home` page.
    // Auto-detection used to resolve `HomePage` to it and delete it silently,
    // leaving the route pointing at nothing — the page's own canonical name is
    // `home`, so the substate/page resolver never saw a conflict to report.
    final connector = fx.file('app/lib/connectors/home_page_connector.dart');
    expect(connector.existsSync(), isTrue);

    for (final args in [
      ['remove', 'HomePage', '--apply'],
      ['remove', 'HomePage', '--kind', 'connector', '--apply'],
    ]) {
      final res = await runInProcess(fx, args);
      expect(res.exitCode, 64, reason: '${args.join(' ')} should be refused');
      expect(res.stderr, contains('--kind page'));
      expect(
        connector.existsSync(),
        isTrue,
        reason: 'refused, so nothing was deleted',
      );
    }
  });

  test('nothing is written without --apply', () async {
    await ok(['add-widget', 'PreviewMe', '--dir', 'tiles']);
    final res = await runInProcess(fx, [
      'remove',
      'PreviewMe',
      '--kind',
      'widget',
    ]);
    expect(res.exitCode, 0, reason: res.stderr);
    expect(
      fx.file('ui/lib/tiles/preview_me.dart').existsSync(),
      isTrue,
      reason: 'the destructive default is preview, for every kind',
    );
  });

  test('a name that reaches two widgets is refused, never picked', () async {
    // The regression this pins was a "helpful" rule: prefer the spelling typed
    // straight over a suffix expansion of it. With a hand-written `pin.dart`
    // already there, `add-widget Pin -k field` writes `pin_form_field.dart` —
    // and `remove Pin --kind widget --apply` then deleted `pin.dart`, a
    // different widget from the one that same name had just created. Under
    // `--apply` that is unrecoverable, and it broke the round-trip property
    // this file exists to hold.
    fx.put('ui/lib/inputs/pin.dart', 'class Pin {}\n');
    await ok([
      'add-widget',
      'Pin',
      '--dir',
      'inputs',
      '-k',
      'field',
    ]);

    final res = await runInProcess(fx, [
      'remove',
      'Pin',
      '--kind',
      'widget',
      '--apply',
    ]);
    expect(res.exitCode, 64, reason: res.stdout);
    expect(
      fx.file('ui/lib/inputs/pin.dart').existsSync(),
      isTrue,
      reason: 'refused, so neither candidate was touched',
    );
    expect(fx.file('ui/lib/inputs/pin_form_field.dart').existsSync(), isTrue);

    // And the refusal has to name both, with the class that reaches each —
    // one of them may not be reachable by name at all, which is worth saying
    // rather than leaving the reader to discover.
    expect(res.stderr, contains('PinFormField'));
    expect(res.stderr, contains('pin.dart'));

    // The one that *can* be named is removable by that name.
    await ok(['remove', 'PinFormField', '--kind', 'widget', '--apply']);
    expect(fx.file('ui/lib/inputs/pin_form_field.dart').existsSync(), isFalse);
    expect(fx.file('ui/lib/inputs/pin.dart').existsSync(), isTrue);
  });

  test('a name of no kind reports where it looked', () async {
    final res = await runInProcess(fx, ['remove', 'Nope', '--kind', 'model']);
    expect(res.exitCode, 70);
    expect(res.stderr, contains(p.join('models', 'lib', 'nope.dart')));
  });

  test('the resolver answers found, blocked or missing, and nothing else', () {
    // The three are one value rather than a result plus a field the caller
    // had to remember to read afterwards, so each is asserted by its type.
    fx.put('models/lib/task.dart', 'class Task {}\n');
    RemovableLookup lookUp(RemovableKind kind, String name) =>
        RemovableResolver(FrxWorkspace(fx.root)).resolve(
          kind,
          Casing.parse(name),
        );

    expect(
      lookUp(.model, 'task'),
      isA<Found>().having(
        (f) => f.artifact.files.first,
        'file',
        endsWith('task.dart'),
      ),
    );
    expect(lookUp(.model, 'nope'), isA<Missing>());
    expect(
      lookUp(.connector, 'HomePage'),
      isA<Blocked>().having((b) => b.reason, 'reason', contains('--kind page')),
    );
  });

  test('a page-suffixed tab scaffolds one consistent spelling', () async {
    // `add-tabs` handed each --tab name raw to the scaffolder and stemmed to
    // the artifact, so a tab called `BasketPage` produced
    // `class BasketPagePage` inside `basket_page.dart`, a connector importing a
    // `basket_page_page.dart` nobody wrote, and a route registered as
    // `BasketRoute`. Four spellings, exit 0, and a project that does not
    // compile.
    await ok([
      'add-tabs',
      'Main',
      '-t',
      'BasketPage',
      '-t',
      'Profile',
    ]);

    final page = fx.file('ui/lib/pages/basket_page.dart');
    expect(page.existsSync(), isTrue, reason: 'the file the artifact names');
    expect(page.readAsStringSync(), contains('class BasketPage extends'));

    final connector = fx.file('app/lib/connectors/basket_page_connector.dart');
    expect(
      connector.readAsStringSync(),
      contains("import 'package:ui/pages/basket_page.dart';"),
      reason: 'the connector has to import the file that was actually written',
    );
    expect(
      fx.read('app/lib/navigation/app_router.dart'),
      contains('BasketRoute'),
      reason: 'and the route has to match the class auto_route will generate',
    );

    // The shell names the same routes the router registers: the tab bar is the
    // fourth place the spelling appears, and `BasketPageRoute()` there names a
    // class auto_route never generates.
    final shell = fx.read('app/lib/connectors/main_page_connector.dart');
    expect(shell, contains('routes: const [BasketRoute(), ProfileRoute()]'));
    expect(shell, isNot(contains('BasketPageRoute')));
    expect(shell, contains("label: 'Basket'"));
  });

  test('a page registered twice leaves the router and the shell', () async {
    // `add-page` registers it at the top level, `add-tabs --tab` again under
    // the shell. The first registration was the only one removal saw: the
    // nested route and the shell's `DetailsRoute()` tab stayed, naming a
    // connector that had just been deleted.
    await ok(['add-page', 'details']);
    await ok([
      'add-tabs',
      'shell',
      '-t',
      'details',
      '-t',
      'feed',
      '-t',
      'chat',
      '--force',
    ]);
    expect(
      'DetailsRoute.page'.allMatches(
        fx.read('app/lib/navigation/app_router.dart'),
      ),
      hasLength(2),
    );

    await ok(['remove', 'details', '--kind', 'page', '--apply']);
    expect(
      fx.read('app/lib/navigation/app_router.dart'),
      isNot(contains('DetailsRoute')),
    );
    final shell = fx.read('app/lib/connectors/shell_page_connector.dart');
    expect(shell, isNot(contains('DetailsRoute')));
    expect(shell, contains('FeedRoute()'));
  });

  group('the name that created it removes it', () {
    // The property the two directions have to share, and the one nothing was
    // testing: `add` derives a path forward from what the user typed, `remove`
    // derives it backward, and they agreed only by having been written to
    // agree. Every kind, with the name a user would actually type.
    final cases = <String, ({List<String> add, List<String> remove})>{
      'model': (
        add: ['add-model', 'Task'],
        remove: ['Task', '--kind', 'model'],
      ),
      'service': (
        add: ['add-service', 'Sync'],
        remove: ['Sync', '--kind', 'service'],
      ),
      'connector': (
        add: ['add-connector', 'Toolbar'],
        remove: ['Toolbar', '--kind', 'connector'],
      ),
      'action': (
        add: ['add-action', 'ArchiveTask', '--state', 'log_in'],
        remove: ['ArchiveTask', '--kind', 'action'],
      ),
      'widget (no suffix)': (
        add: ['add-widget', 'TaskTile', '--dir', 'tiles'],
        remove: ['TaskTile', '--kind', 'widget'],
      ),
      // The kinds whose scaffolder renames what it was handed: `-k field`
      // writes `PinFormField`, `-k action` writes `SubmitButton`. The file on
      // disk is named after the class, not after the argument.
      'widget (--kind field)': (
        add: ['add-widget', 'Pin', '--dir', 'inputs', '--kind', 'field'],
        remove: ['Pin', '--kind', 'widget'],
      ),
      'widget (--kind action)': (
        add: ['add-widget', 'Submit', '--dir', 'buttons', '--kind', 'action'],
        remove: ['Submit', '--kind', 'widget'],
      ),
      // The name a user reaches for having just read the class. `add` never
      // stripped the suffix and `remove` always did, so `ArchiveTaskAction`
      // scaffolded `ArchiveTaskActionAction` in
      // `archive_task_action_action.dart` while removal looked for
      // `archive_task_action.dart`.
      'action (already suffixed)': (
        add: ['add-action', 'ArchiveTaskAction', '--state', 'log_in'],
        remove: ['ArchiveTaskAction', '--kind', 'action'],
      ),
      'connector (already suffixed)': (
        add: ['add-connector', 'ToolbarConnector'],
        remove: ['ToolbarConnector', '--kind', 'connector'],
      ),
      // Missed the first time, on the premise that `service` had no suffix
      // rule. `add-service` writes `class <Name>Service`, so it has one, and
      // `SyncService` scaffolded `SyncServiceService`.
      'service (already suffixed)': (
        add: ['add-service', 'SyncService'],
        remove: ['SyncService', '--kind', 'service'],
      ),
      // `add-enum` and `add-model` write to one directory and
      // `remove --kind model` covers both — untested until now, which is what
      // the ticket asked for rather than what it got.
      'enum': (
        add: ['add-enum', 'Status', '--value', 'pending', '--value', 'done'],
        remove: ['Status', '--kind', 'model'],
      ),
      // The two wired kinds — separate code paths in `remove_command`
      // (`_removeSubstate`, `_removePage`) that "every kind" did not cover.
      // `add-page HomePage` wrote `home_page_page.dart` with connector
      // `HomePagePageConnector` and route `HomePageRoute`, and the round trip
      // could not see it because removal did not strip either: the two
      // directions agreed on the wrong answer.
      'page': (
        add: ['add-page', 'Checkout'],
        remove: ['Checkout', '--kind', 'page'],
      ),
      'page (already suffixed)': (
        add: ['add-page', 'BasketPage'],
        remove: ['BasketPage', '--kind', 'page'],
      ),
      'substate': (
        add: ['add-substate', 'cart'],
        remove: ['cart', '--kind', 'substate'],
      ),
      // The doubled case for pages, which the widget row had and this did not
      // — which is why a double strip (once at the command, once in
      // `PageArtifact`) passed: the class went to `CheckoutPagePage`, the file
      // to `checkout_page.dart` and the route to `CheckoutRoute`, all three
      // disagreeing, at exit 0.
      'page (suffix already doubled)': (
        add: ['add-page', 'CheckoutPagePage'],
        remove: ['CheckoutPagePage', '--kind', 'page'],
      ),
      // The stripping had to be symmetric, not merely present: the scaffolder
      // stripped twice and removal once, so a doubly-suffixed name wrote
      // `submit_button.dart` and was looked for at `submit_button_button.dart`.
      'widget (suffix already doubled)': (
        add: [
          'add-widget',
          'SubmitButtonButton',
          '--dir',
          'buttons',
          '--kind',
          'action',
        ],
        remove: ['SubmitButtonButton', '--kind', 'widget'],
      ),
    };

    // What a case builds on, laid down before the snapshot so it is not part
    // of what removal has to take back: a connector constructs a widget, and
    // refuses to import one that is not there.
    const given = <String, List<String>>{
      'connector': ['add-widget', 'Toolbar', '--dir', 'bars'],
      'connector (already suffixed)': [
        'add-widget',
        'Toolbar',
        '--dir',
        'bars',
      ],
    };

    /// Every file under the fixture, by repo-relative path.
    Set<String> files() => {
      for (final e in fx.root.listSync(recursive: true).whereType<File>())
        p.relative(e.path, from: fx.root.path),
    };

    for (final entry in cases.entries) {
      test(entry.key, () async {
        if (given[entry.key] case final setup?) {
          await ok(setup);
        }
        final before = files();
        await ok(entry.value.add);
        final written = files().difference(before);
        expect(
          written,
          isNotEmpty,
          reason: '${entry.value.add.join(' ')} wrote nothing',
        );

        final res = await runInProcess(fx, [
          'remove',
          ...entry.value.remove,
          '--apply',
        ]);
        expect(
          res.exitCode,
          0,
          reason:
              'scaffolded with `${entry.value.add.join(' ')}`, so '
              '`frx remove ${entry.value.remove.join(' ')}` has to find it.\n'
              '${res.stderr}',
        );

        // The criterion, not merely "it exited 0": removal takes back exactly
        // what scaffolding wrote. A `remove` that finds the artifact and leaves
        // half of it is the failure `rm` already had.
        expect(
          files().intersection(written),
          isEmpty,
          reason:
              'left behind by `frx remove ${entry.value.remove.join(' ')}`: '
              '${files().intersection(written).join(', ')}',
        );
      });
    }
  });
}
