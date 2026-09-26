import 'dart:io';

import 'package:path/path.dart' as p;

import '../audit/finding.dart';
import '../command_runner.dart';
import '../commands/frx_command.dart';
import '../engine/changeset.dart';
import '../engine/write_path.dart';
import '../graph/graph_model.dart';
import '../model/artifact_files.dart';
import '../model/page_artifact.dart';
import '../model/substate_artifact.dart';
import '../scaffold/package_scaffold.dart';
import '../util/casing.dart';
import '../workspace/frx_workspace.dart';

/// The CLI's contract, emitted as TypeScript the extension imports.
///
/// **Why generate rather than assert.** `completions_command` already proves
/// the seam: it reads `option.allowed` off the parser, so shell completion
/// cannot drift, ever. Everything the editor knows was hand-copied instead —
/// the marker path four times, `remove --kind` in seven places, and four more
/// `--kind` sets that no test covered at all. `extension_contract_test` stood
/// in for the missing seam by regexing the TypeScript, and its fifth check
/// asserts that a constant does *not* exist, which is a test whose job is to
/// stop a duplicate coming back.
///
/// The same shape as `SkillGen` and the packed template: derived from the
/// command objects, written to disk because the consumer's CI has Node and no
/// Dart, and guarded by a freshness test rather than by anyone remembering.
///
/// **Values only.** What must not drift is the set a flag accepts. The prose
/// beside each value in a picker is the editor's, and it stays there — joined
/// to this by a `Record<Kind<'x'>, …>`, so adding a kind in Dart makes the
/// TypeScript fail to compile until somebody writes its description.
class ContractGen {
  const ContractGen._();

  /// Path (repo-relative) to content, ready to write.
  ///
  /// Two files, because the extension is two programs: `graph.d.ts` carries
  /// the graph's kinds as types alone, for the Map's page script — see
  /// [_graphTypes].
  static Map<String, String> generate() => {
    'tools/vscode/src/generated/contract.ts': _contract(),
    'tools/vscode/src/generated/graph.d.ts': _graphTypes(),
  };

  /// Every `--kind` in the CLI, by the command that takes it.
  ///
  /// Read live off the parsers, so a value added to an enum and surfaced
  /// through `allowed` arrives here without anyone deciding to bring it.
  static Map<String, List<String>> kinds() {
    final runner = FrxRunner();
    final out = <String, List<String>>{};
    for (final command in runner.commands.values) {
      final allowed = command.argParser.options['kind']?.allowed;
      if (allowed == null) {
        continue;
      }
      // `add-substate` → `substate`; `remove` and `rename` keep their own name,
      // since their kinds are artifact kinds rather than a flavour of one
      // thing.
      final key = createdKindOf(command.name) ?? command.name;
      out[key] = allowed.toList();
    }
    return out;
  }

  /// One section per constant, a blank line between them. Each section is
  /// written as the TypeScript it emits, with only the values interpolated.
  static String _contract() => [
    _banner,
    _marker(),
    _kinds(),
    _fixes(),
    _exit(),
    _builds(),
    _packages(),
    _layout(),
    _graph(),
    _changeOps(),
    _generated(),
    _namingCases(),
  ].join('\n');

  static const _banner = '''
// AUTO-GENERATED — DO NOT EDIT.
// Produced by `cd tools && dart run :xtask contract`.
//
// The CLI is the author of everything here: the `--kind` sets
// come off each command's own ArgParser, the marker off
// FrxWorkspace, the fix ids off the sealed Fix hierarchy, the
// graph's kinds off its enums. Edit the Dart and re-run;
// contract_freshness_test.dart fails on a stale copy, so
// `dart run :xtask check` and CI catch it.
''';

  static String _marker() =>
      '''
/**
 * The file `frx` keys on to decide where a project begins.
 *
 * Slash-separated, as the CLI states it. Join it with the
 * platform separator before touching the filesystem.
 */
export const MARKER_PATH = '${FrxWorkspace.marker}';
''';

  static String _kinds() {
    // The key is quoted because it comes from a command name: the first
    // hyphenated one to gain a `--kind` would emit `theme-extension: [...]`,
    // which is not a legal object key. `contract_freshness_test` compares
    // the generated string against itself, so it would pass while `tsc`
    // failed on a file this wrote.
    final rows = [
      for (final entry in kinds().entries)
        "  '${entry.key}': [${_quoted(entry.value)}],",
    ].join('\n');
    return '''
/** Every `--kind` the CLI accepts, by the artifact it makes. */
export const KINDS = {
$rows
} as const;

/** The values one `--kind` accepts, as a union. */
export type Kind<K extends keyof typeof KINDS> = (typeof KINDS)[K][number];
''';
  }

  static String _fixes() =>
      '''
/**
 * The remedies `frx doctor --fix` can apply.
 *
 * The wire values the editor keys its quick-fixes on —
 * additive only, since an older extension has to keep
 * working against a newer CLI.
 */
export const FIX_IDS = [${_quoted(_fixIds())}] as const;

export type FixId = (typeof FIX_IDS)[number];
''';

  static String _exit() =>
      '''
/**
 * What a non-zero `frx` exit means.
 *
 * The editor keys on both: `scaffold.ts` offers an overwrite
 * on a FAILURE that says [OVERWRITE_HINT], `artifact.ts` raises
 * a disambiguation picker on USAGE. sysexits.h values, as a
 * shell expects.
 */
export const EXIT = {
  usage: ${FrxRunner.exitUsage},
  failure: ${FrxRunner.exitFailure},
} as const;

/**
 * The stderr line that marks an exit-70 refusal as a collision.
 *
 * FAILURE is every refusal — a missing package, an unknown
 * substate, a rolled-back changeset — and only this one is
 * answered by `--force`.
 */
export const OVERWRITE_HINT = '${_escape(kOverwriteHint)}';
''';

  /// The commands that take `-b`, read off each parser the way [kinds] reads
  /// `--kind`.
  ///
  /// The editor used to decide for itself which scaffolds needed codegen, and
  /// ran `dart run build_runner build` in a package it guessed from a path in
  /// the human report. Which package to build, and how — a removed page wants
  /// a clean first — is the CLI's to know; the editor now only asks for the
  /// build, on exactly the commands that can run one.
  static Iterable<String> buildingCommands() => [
    for (final command in FrxRunner().visibleCommands)
      if (command.argParser.options.containsKey('build-runner')) command.name,
  ];

  static String _builds() =>
      '''
/**
 * The commands that take `-b` — build_runner in the package
 * the command wrote to, after writing.
 *
 * The editor adds the flag to these and to no others; which
 * package, and how, is the CLI's.
 */
export const BUILD_COMMANDS = [${_quoted(buildingCommands())}] as const;
''';

  /// The optional workspace members `add-package` knows how to create.
  ///
  /// The editor had its own copy — three rows of directory and blurb — with the
  /// comment "hand-written rather than derived: `add-package` takes its kind as
  /// a positional, so there is no `--kind` list for the generator to harvest".
  /// True of the parser and beside the point: the catalogue is an enum, and an
  /// enum is data whether or not a flag happens to expose it.
  static String _packages() {
    final rows = [
      for (final kind in PackageKind.values)
        "  { dir: '${kind.dir}', summary: '${_escape(kind.summary)}' },",
    ].join('\n');
    return '''
/**
 * The optional workspace members `add-package` creates.
 *
 * `dir` is the argument the command takes and the folder it
 * writes; `summary` is the CLI's own one-liner for it.
 */
export const PACKAGES = [
$rows
] as const;

/** One optional package's directory, as a union. */
export type PackageDir = (typeof PACKAGES)[number]['dir'];
''';
  }

  /// Where the conventional files live, for the providers that key on a path.
  ///
  /// **Read off `FrxWorkspace` and `PageArtifact` rather than transcribed**:
  /// the generator builds a workspace at a sentinel root and asks it, so a
  /// directory that moves in Dart moves here. `codelens.ts` had the layout
  /// spelled out in four regexes and two `path.join`s, which is the same class
  /// of copy as the `--kind` sets — a lens that silently stops appearing is how
  /// it would have been noticed.
  static String _layout() {
    // A sentinel root the relative paths are taken against. Nothing touches the
    // filesystem: every one of these getters is a `join`.
    const root = '/__frx__';
    final repo = FrxWorkspace(Directory(root));
    String rel(Directory dir) =>
        p.url.joinAll(p.split(p.relative(dir.path, from: root)));

    // The suffixes, asked of the artifact that states them rather than typed
    // out: `PageArtifact` names the classes, and the files are those in snake.
    const stem = 'SampleName';
    final sample = Casing.parse('sample_name');
    final page = PageArtifact(sample);
    String suffix(String className) =>
        '_${Casing.parse(className.substring(stem.length)).snake}.dart';

    // The two whose owners name a file rather than a class: a substate's state
    // model and a widget's connector — the latter what `add-connector` writes,
    // told apart from the page connector above by this suffix alone. Each is
    // the file's name past the sample's own.
    final stateFile = SubstateArtifact(sample).stateFile(repo.businessRedux);
    String tail(String file) => p.basename(file).substring(sample.snake.length);

    return '''
/**
 * Where the conventional files live, slash-separated and
 * relative to the repo root.
 *
 * Join with the platform separator before touching disk.
 * `ui` is the root a `package:ui/` import resolves under;
 * `stateDir` is the folder inside a substate's own that holds
 * its state model.
 */
export const LAYOUT = {
  ui: '${rel(repo.uiLib)}',
  pages: '${rel(repo.uiPages)}',
  connectors: '${rel(repo.appConnectors)}',
  redux: '${rel(repo.businessRedux)}',
  stateDir: '${p.basename(stateFile.parent.path)}',
  pageSuffix: '${suffix(page.pageClass)}',
  connectorSuffix: '${suffix(page.connectorClass)}',
  widgetConnectorSuffix: '${tail(connectorFile(repo, sample))}',
  stateSuffix: '${tail(stateFile.path)}',
} as const;
''';
  }

  /// The kinds of node and edge `frx graph --json` emits.
  ///
  /// The editor had them as two hand-kept unions in `queries.ts` and two
  /// string sets in the Map's page, which classified the edge kinds it happened
  /// to know and sent any other down a default branch. Emitted off the enums,
  /// a kind added in Dart reaches every `Record<EdgeKind, …>` as a compile
  /// error until somebody decides what it means.
  static String _graph() =>
      '''
/**
 * What a node of `frx graph --json` is — `NodeKind` in
 * graph_model.dart.
 *
 * `field` is never a node: the orphan list names one by the
 * same record every other orphan has.
 */
export const NODE_KINDS = [${_quoted(NodeKind.values.map((k) => k.name))}] as const;

export type NodeKind = (typeof NODE_KINDS)[number];

/** How two nodes relate — `EdgeKind` in graph_model.dart. */
export const EDGE_KINDS = [${_quoted(EdgeKind.values.map((k) => k.name))}] as const;

export type EdgeKind = (typeof EDGE_KINDS)[number];
''';

  /// The graph's kinds again, as types alone, for the Map's page script.
  ///
  /// The page is a plain browser script compiled as its own program
  /// (`tsconfig.page.json`, rooted at `src/page`), and a module with values
  /// cannot enter it: `contract.ts` would have to be emitted beside the page,
  /// outside its root. A declaration file can be read from anywhere and emits
  /// nothing, so the unions are stated here as well — both from the same enum,
  /// in the same run.
  static String _graphTypes() {
    String union(Iterable<Enum> values) =>
        values.map((k) => "'${k.name}'").join(' | ');
    return '''
// AUTO-GENERATED — DO NOT EDIT.
// Produced by `cd tools && dart run :xtask contract`.
//
// The graph's kinds as types alone, for the FRX Map's page script,
// which is a program of its own and cannot import contract.ts. The
// same unions, from the same Dart enums, as contract.ts derives from
// NODE_KINDS and EDGE_KINDS.

/** What a node of `frx graph --json` is — `NodeKind` in graph_model.dart. */
export type NodeKind = ${union(NodeKind.values)};

/** How two nodes relate — `EdgeKind` in graph_model.dart. */
export type EdgeKind = ${union(EdgeKind.values)};
''';
  }

  static String _changeOps() =>
      '''
/**
 * The operations a writing command's `--json` changeset names,
 * as `operationOf` in changeset.dart decides them.
 *
 * Additive only, like the rest of the format: a consumer meets
 * an operation newer than itself by its name.
 */
export const CHANGE_OPS = [${_quoted(changeOps())}] as const;

export type ChangeOp = (typeof CHANGE_OPS)[number];
''';

  /// Every operation the machine write format can name, asked of
  /// [operationOf] — the one place a verb is decided — one [Change] of each
  /// kind.
  ///
  /// [WriteFile] is asked twice, because it reads the disk to choose between
  /// `create` and `overwrite`: once about a path that cannot exist, and once
  /// about one that must — the executable running this.
  static Iterable<String> changeOps() => [
    for (final change in <Change>[
      const WriteFile('/__frx__/not-there', ''),
      WriteFile(Platform.resolvedExecutable, ''),
      const EditFile('', before: '', after: ''),
      const DeleteFile(''),
      const DeleteDirectory(''),
      const MoveFile(from: '', path: ''),
    ])
      _opOf(change),
  ];

  /// The compile-time guard the list above needs, as [_idOf] is for the fix
  /// ids: exhaustive over the sealed [Change], so a sixth kind of change stops
  /// the generator compiling until it is asked for its verb too.
  static String _opOf(Change change) => switch (change) {
    WriteFile() => operationOf(change),
    EditFile() => operationOf(change),
    DeleteFile() => operationOf(change),
    DeleteDirectory() => operationOf(change),
    MoveFile() => operationOf(change),
  };

  static String _generated() =>
      '''
/**
 * What build_runner writes, by suffix — `FrxWorkspace.isGenerated`.
 *
 * A change to one says nothing its source did not, so the
 * editor does not refresh on them.
 */
export const GENERATED_SUFFIXES = [${_quoted(FrxWorkspace.generatedSuffixes)}] as const;
''';

  /// Worked examples of the CLI's casing, for the extension's own tests.
  ///
  /// **The one part of the contract that cannot be a value.** `naming.ts`
  /// re-implements `Casing` because a conversion is an algorithm, and there is
  /// no emitting an algorithm as data; calling the CLI per keystroke to
  /// validate a name is not a trade worth making. What *can* cross the seam is
  /// evidence: the CLI's own answers for a corpus chosen to hit the cases the
  /// two implementations could differ on, asserted by
  /// `vscode/test/naming.test.ts`. Drift becomes a failing test rather than a
  /// picker that quietly proposes the wrong class name.
  static String _namingCases() {
    // snake_case only, because that is the input class the extension gets:
    // `camelOf` and `pascalOf` are fed folder names off disk. `Casing` accepts
    // any spelling and the two really do differ on `ABCWidget` — asserting a
    // case neither side is asked would be inventing a disagreement.
    const corpus = [
      'my_profile',
      'log_in',
      'a',
      'theme',
      'user2_fa',
      'my__profile',
      'log_in_with_email',
    ];
    final rows = corpus.map(_namingCase).join('\n');
    return '''
/**
 * What the CLI's `Casing` answers, for `naming.test.ts`.
 *
 * `naming.ts` re-implements the conversion because an
 * algorithm is not emittable as data. This is how the two
 * are held together: snake_case in, since that is what the
 * editor is ever handed.
 */
export const NAMING_CASES = [
$rows
] as const;
''';
  }

  static String _namingCase(String input) {
    final c = Casing.parse(input);
    return "  { input: '$input', camel: '${c.camel}', pascal: '${c.pascal}', "
        "snake: '${c.snake}' },";
  }

  /// A TypeScript string-literal list: `'a', 'b'`.
  static String _quoted(Iterable<String> values) =>
      values.map((v) => "'$v'").join(', ');

  static String _escape(String s) =>
      s.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  /// The remedy ids.
  ///
  /// The list is written out — `Fix` being sealed does not make a
  /// `const <Fix>[]` literal exhaustive, and the first version of this claimed
  /// it did. What makes it exhaustive is [_idOf]: a fourth subclass makes that
  /// switch non-exhaustive and the generator stops compiling until the id is
  /// listed.
  static Iterable<String> _fixIds() => const <Fix>[
    BuildRunnerFix(''),
    OrphanFix(''),
    FlowDocsFix(),
    SkillsFix(),
  ].map(_idOf);

  /// The compile-time guard the list needs.
  ///
  /// Exhaustive over the sealed hierarchy, so adding a remedy to `Fix` is a
  /// compile error here rather than a quick-fix that reaches the Problems panel
  /// with no label — `code_actions.ts` widens to index, deliberately, so
  /// nothing downstream would have failed.
  static String _idOf(Fix fix) => switch (fix) {
    BuildRunnerFix() => fix.id,
    OrphanFix() => fix.id,
    FlowDocsFix() => fix.id,
    SkillsFix() => fix.id,
  };
}
