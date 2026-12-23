import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:tools/src/command_runner.dart';
import 'package:tools/src/scaffold/package_scaffold.dart';
import 'package:tools/src/workspace/frx_workspace.dart';

import 'support/paths.dart';

/// The contract between the CLI and the VS Code extension, checked from the
/// side that owns it.
///
/// The extension is a front for `frx`, so it knows things the CLI also knows:
/// which commands exist, what each accepts. Nothing compared the two. The
/// extension's own `validate-manifest.ts` checks its `package.json` against its
/// own TypeScript and never reads the CLI at all — and its CI job has Node but
/// no Dart, so it cannot. This is the Dart side of that gate, where both the
/// command list and a Dart toolchain are already present.
///
/// It exists because the drift had already happened twice: `add-nav` shipped in
/// the CLI and the extension had never heard of it, and the mixin catalogue had
/// drifted to eight of the ten before it was read live.
void main() {
  final vscode = Directory(p.join(toolsRoot, 'vscode'));
  if (!vscode.existsSync()) {
    test('the extension contract', () {
      markTestSkipped('no vscode/ beside the CLI');
    });
    return;
  }

  final commands = FrxRunner().commands.values
      .where((c) => !c.hidden)
      .map((c) => c.name)
      .toSet();

  late String source;
  setUpAll(() {
    source = [
      for (final f
          in vscode
              .listSync(recursive: true)
              .whereType<File>()
              .where(
                (f) =>
                    f.path.endsWith('.ts') &&
                    !f.path.contains('node_modules') &&
                    !f.path.contains(p.join('vscode', 'out')) &&
                    !f.path.contains(p.join('vscode', 'test')),
              ))
        f.readAsStringSync(),
    ].join('\n');
  });

  test('every frx command the extension invokes exists', () {
    // The failure this catches is quiet in the other direction: the extension
    // spawns a command that does not exist, frx exits 64, and the user sees
    // "FRX failed (exit 64)" with no clue which name is wrong.
    final invoked = RegExp(
      "'(add-[a-z-]+|list-[a-z-]+|remove|rename|doctor|graph|flow|which|new"
      "|watch)'",
    ).allMatches(source).map((m) => m.group(1)!).toSet();
    expect(invoked, isNotEmpty, reason: 'found no frx invocations to check');
    expect(
      invoked.difference(commands),
      isEmpty,
      reason: 'the extension invokes a command frx does not have',
    );
  });

  test('every frx command is either surfaced or deliberately not', () {
    // The one that catches `add-nav`. Not every command needs a button — but
    // the decision has to be written down, not left as an omission nobody can
    // tell from an oversight.
    final mentioned = {
      for (final c in commands)
        if (source.contains("'$c'")) c,
    };
    expect(
      commands.difference(mentioned).difference(_notInTheEditor),
      isEmpty,
      reason:
          'frx has a command the extension never mentions. Surface it, or add '
          'it to _notInTheEditor with the reason.',
    );
    expect(
      _notInTheEditor.difference(commands),
      isEmpty,
      reason: '_notInTheEditor names a command that no longer exists',
    );
  });

  test('every declared command is in both the palette and the overlay', () {
    // The mirror rule: one inventory, two renderings. It tightens the check
    // above rather than adding a new one — same question ("surfaced, or
    // deliberately not, with the reason written down"), asked of the editor's
    // own commands instead of the CLI's.
    //
    // It matters more than usual here, because the defect it fixes *was* drift
    // nobody noticed: the two surfaces had come apart in both directions, and
    // the manifest's shape hides that — in this editor, no palette entry means
    // "visible in every workspace", not "hidden".
    final manifest = jsonDecode(
      File(p.join(vscode.path, 'package.json')).readAsStringSync(),
    ) as Map<String, Object?>;
    final contributes = manifest['contributes']! as Map<String, Object?>;
    final declared = {
      for (final c
          in (contributes['commands']! as List<Object?>)
              .cast<Map<String, Object?>>())
        c['command']! as String,
    };
    final palette = {
      for (final e
          in ((contributes['menus']! as Map<String, Object?>)['commandPalette']!
                  as List<Object?>)
              .cast<Map<String, Object?>>())
        e['command']! as String: e['when']! as String,
    };
    final overlay = RegExp(r"command:\s*'(frx\.[A-Za-z]+)'")
        .allMatches(
          File(
            p.join(vscode.path, 'src', 'commands', 'menu.ts'),
          ).readAsStringSync(),
        )
        .map((m) => m.group(1)!)
        .toSet();

    expect(declared, isNotEmpty);

    for (final command in declared) {
      // A command with no palette entry is not hidden — it is visible in every
      // workspace, contradicting the documented claim that everything is gated
      // on real project markers.
      expect(
        palette,
        contains(command),
        reason:
            '$command has no commandPalette entry, so it appears in an '
            'unrelated workspace.',
      );
      if (_notInThePalette.containsKey(command)) {
        expect(
          palette[command],
          'false',
          reason: '$command is allowlisted out of the palette but not hidden',
        );
      } else {
        expect(
          palette[command],
          'frx.isMonorepo',
          reason:
              '$command is in the palette but not gated on the monorepo. '
              'Gate it, or add it to _notInThePalette with the reason.',
        );
      }
      if (!_notInTheOverlay.containsKey(command)) {
        expect(
          overlay,
          contains(command),
          reason:
              '$command is in the palette but not in the overlay. Add it to '
              'the inventory, or to _notInTheOverlay with the reason.',
        );
      }
    }

    // The other direction: an overlay row for a command that does not exist is
    // a dead entry, which is how the last drift started.
    expect(overlay.difference(declared), isEmpty);
    for (final absent in [..._notInThePalette.keys, ..._notInTheOverlay.keys]) {
      expect(
        declared,
        contains(absent),
        reason: 'the allowlist names $absent, which no longer exists',
      );
    }
  });

  test('the editor derives its kinds rather than declaring them', () {
    // This used to read `remove --kind` off the live parser and compare it
    // against a regex extraction of `ARTIFACT_KINDS` from `ui.ts` — a test
    // standing in for a seam, and one that covered only the one set of five.
    // The seam exists now: `ContractGen` writes `src/generated/contract.ts`
    // from every command's own ArgParser, `contract_freshness_test` fails on a
    // stale copy, and `tsc` fails on a blurb missing for a new kind.
    //
    // What is left to check is that the editor still *reads* it. A hand-written
    // list that happened to be correct today would pass every other gate.
    final ui = File(p.join(vscode.path, 'src', 'ui.ts')).readAsStringSync();
    final decl = RegExp('export const ARTIFACT_KINDS = (.+);').firstMatch(ui);
    expect(
      decl,
      isNotNull,
      reason: 'ARTIFACT_KINDS is gone from ui.ts — nothing left to check',
    );
    // The whole right-hand side, not a substring of it. `contains(...)` was
    // satisfied by `KINDS.remove.slice(0, 2)` and `KINDS.remove.filter(...)` —
    // the editor offering fewer kinds than the CLI accepts, which is exactly
    // the drift the set-comparison this replaced was written to catch. `tsc`
    // does not object either: a narrowed array is still assignable.
    expect(
      decl!.group(1),
      'KINDS.remove',
      reason:
          'ui.ts must take the generated list whole. Anything that narrows or '
          'reorders it puts the editor back out of step with `remove --kind`, '
          'which is what the generated contract exists to prevent.',
    );
  });

  test('the editor derives its package list rather than declaring it', () {
    // The copy this replaces carried its own reason: "hand-written rather than
    // derived — `add-package` takes its kind as a positional, so there is no
    // `--kind` list for the generator to harvest". True of the parser and
    // beside the point; the catalogue is an enum, and an enum is data whether
    // or not a flag exposes it. `PACKAGES` is that enum, and this is the check
    // that the editor still reads it rather than listing three rows again.
    final create = File(
      p.join(vscode.path, 'src', 'commands', 'scaffolders.ts'),
    ).readAsStringSync();
    for (final kind in PackageKind.values) {
      expect(
        RegExp("pkg:\\s*'${kind.dir}'").hasMatch(create),
        isFalse,
        reason:
            'scaffolders.ts declares the "${kind.dir}" row itself. Map it out '
            'of PACKAGES, so a fourth package cannot be offered as three.',
      );
    }
    expect(
      create,
      contains('PACKAGES.map('),
      reason: 'the picker has stopped reading the generated catalogue',
    );
  });

  test('the editor types graph and changeset by the generated kinds', () {
    // The unions in `queries.ts`, the op labels in `plan_files.ts` and the Map
    // page's edge classes were each hand-kept, and the page's two sets sent a
    // kind they did not know down a default branch. `tsc` holds a
    // `Record<EdgeKind, …>` complete — but only while the editor still names
    // the generated type rather than a list of its own, which is this check.
    final expectations = {
      'queries.ts': ['kind: NodeKind;', 'kind: EdgeKind;', 'op: ChangeOp;'],
      'plan_files.ts': ['Record<ChangeOp,'],
      'plan_view.ts': ['Record<ChangeOp,'],
      p.join('page', 'state.ts'): ['Record<EdgeKind,'],
      'refresh.ts': ['GENERATED_SUFFIXES'],
    };
    for (final MapEntry(key: file, value: needles) in expectations.entries) {
      final text = File(p.join(vscode.path, 'src', file)).readAsStringSync();
      for (final needle in needles) {
        expect(
          text,
          contains(needle),
          reason: '$file no longer reads `$needle` from the generated contract',
        );
      }
    }
  });

  test('the editor keeps no second statement of the file layout', () {
    // `codelens.ts` matched `\\connectors\\(\\w+)_page_connector.dart` and
    // joined `ui/lib/pages` by hand; the folder watchers globbed
    // `business/lib/redux/**`; an error message spelled the marker out.
    // Renaming a directory in Dart breaks none of that — the lens stops
    // appearing, the tree stops refreshing — on providers nobody re-tests
    // after moving a folder. They read `LAYOUT` and `MARKER_PATH`, and this
    // pins it across the whole of `src/`, the generated contract aside.
    //
    // Code only. Comment lines are dropped first: a header that *describes*
    // the shapes in prose is what a header is for, and none of the forms
    // below reads as English.
    final forms = <String, RegExp>{
      'a joined layout path': RegExp("'(?:ui|app|business)', 'lib'"),
      'a slashed layout path': RegExp('[\'"`](?:ui|app|business)/lib\\b'),
      'a layout suffix': RegExp(
        '[\'"`]_(?:page_connector|page|state|connector)\\.dart[\'"`]',
      ),
      'a layout suffix, escaped for a regex': RegExp(
        r'_(?:page_connector|page|state|connector)\\+\.dart',
      ),
      "the state model's folder": RegExp(r'''['"`]models['"`/]|\}models\\'''),
      'the marker': RegExp(RegExp.escape(FrxWorkspace.marker)),
    };
    final generated = p.join(vscode.path, 'src', 'generated');
    final files = Directory(p.join(vscode.path, 'src'))
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.ts') && !p.isWithin(generated, f.path));
    for (final file in files) {
      final code = file
          .readAsLinesSync()
          .where((line) {
            final t = line.trimLeft();
            return !t.startsWith('//') &&
                !t.startsWith('*') &&
                !t.startsWith('/*');
          })
          .join('\n');
      final name = p.relative(file.path, from: vscode.path);
      for (final MapEntry(key: what, value: form) in forms.entries) {
        expect(
          form.hasMatch(code),
          isFalse,
          reason:
              '$name spells out $what (${form.firstMatch(code)?[0]}) instead '
              "of reading the generated contract — the layout is the CLI's "
              'to state.',
        );
      }
    }
    for (final reader in ['codelens.ts', 'source_watcher.ts']) {
      expect(
        File(p.join(vscode.path, 'src', reader)).readAsStringSync(),
        contains('LAYOUT.'),
        reason: '$reader has stopped reading LAYOUT — nothing left to check',
      );
    }
  });

  test('the editor keeps no copy of the non-substate folder list', () {
    // There was one, and it was deliberate: the "New here" folder entry had a
    // right-clicked folder and no resolved workspace, so it could not consult
    // the CLI live. Removing that entry removed the copy's only justification —
    // so what used to be pinned as "these two agree" is now pinned as "there is
    // only one of them", which is the stronger property.
    expect(
      source,
      isNot(contains('NOT_SUBSTATE_DIRS')),
      reason:
          'the extension is keeping a second statement of '
          'FrxWorkspace.notSubstateDirs. Read it from the CLI instead.',
    );
  });
}

/// Editor commands deliberately absent from the palette, and why.
///
/// The rule's subject is capabilities of the *tooling* — things that change the
/// code or reveal something about it. A control that acts on the tooling's own
/// UI is not one.
const _notInThePalette = {
  // Refreshing a view acts on the view, the way a scrollbar does. It stays on
  // the tree's own title bar, where the thing it refreshes is.
  'frx.refreshTree': 'acts on the view, not on the code',
  // The two buttons of the Health section's Watch row. By name it is one
  // capability, `frx.toggleWatch`, which both of them call.
  'frx.watchStart': 'the Watch row’s button; the palette has the toggle',
  'frx.watchStop': 'the Watch row’s button; the palette has the toggle',
  // The three answers a shown plan takes. Each acts on one open document and is
  // meaningless without it: they live on that document's own toolbar, the way
  // `frx.refreshTree` lives on the tree's. Reaching them from the palette would
  // also break the rule the plan exists to keep — that nothing is applied
  // sight-unseen — since a palette is reachable from anywhere but the plan.
  'frx.planApply': 'answers the open plan, on the plan’s own toolbar',
  'frx.planDiscard': 'answers the open plan, on the plan’s own toolbar',
  'frx.planShow': 'reveals the open plan, from the status bar',
};

/// Editor commands deliberately absent from the overlay, and why.
const _notInTheOverlay = {
  'frx.refreshTree': 'acts on the view, not on the code',
  // It *is* the overlay. A row that reopened it would be a mirror facing
  // itself.
  'frx.menu': 'it is the overlay',
  // The panel's `+`: the overlay with only what adds something in it.
  'frx.add': 'it is the overlay’s creating half',
  'frx.watchStart': 'the Watch row’s button; the overlay has the toggle',
  'frx.watchStop': 'the Watch row’s button; the overlay has the toggle',
  // The overlay lists work you can start. Answering a plan already in front of
  // you is the finish of work started elsewhere, not a way in.
  'frx.planApply': 'answers the open plan, on the plan’s own toolbar',
  'frx.planDiscard': 'answers the open plan, on the plan’s own toolbar',
  'frx.planShow': 'reveals the open plan, from the status bar',
};

/// CLI commands the extension deliberately does not surface, and why.
const _notInTheEditor = {
  // The editor reaches it the way a user would want it reached: `doctor`
  // reports skills that are not what this frx generates, and the finding
  // carries the `skills` remedy, so it arrives as a quick-fix in the Problems
  // panel rather than as a button somebody has to think to press. A palette
  // entry would be a second way to do a thing whose whole trigger is the
  // audit noticing.
  'update-skills',
  // A stdin wizard. The editor offers each scaffolder by name instead, and a
  // QuickPick cannot drive a prompt loop over a pipe.
  'new',
  // It creates a *new* monorepo somewhere else. Every other command acts on the
  // project the editor has open; this one is what you run before there is one,
  // so a button inside an open monorepo would be offering to leave it.
  'create',
  // Shell completion installer — nothing for an editor to do with it.
  'completions',
  // The editor runs build_runner through its own watch control, which owns the
  // status bar item and the output channel.
  'watch',
  // `graph` answers both, and more: the tree, the Map and the pickers read
  // the one graph a session holds, once per change, not two lists beside it.
  'list-substates',
  'list-routes',
  // Its input is a declaration file — reviewable, diffable, committable, and
  // written by whoever wants a feature's worth of artifacts wired at once. The
  // editor's equivalent is the guided flows, one artifact at a time; a button
  // that runs a file you have already got open in it adds nothing an editor is
  // for.
  'batch',
  // `doctor` for one file, for a hook that has a tenth of a second. The editor
  // re-audits the whole project on every save and shows all of it in Problems.
  'check',
};
