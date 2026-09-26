// AUTO-GENERATED — DO NOT EDIT.
// Produced by `cd tools && dart run :xtask contract`.
//
// The CLI is the author of everything here: the `--kind` sets
// come off each command's own ArgParser, the marker off
// FrxWorkspace, the fix ids off the sealed Fix hierarchy, the
// graph's kinds off its enums. Edit the Dart and re-run;
// contract_freshness_test.dart fails on a stale copy, so
// `dart run :xtask check` and CI catch it.

/**
 * The file `frx` keys on to decide where a project begins.
 *
 * Slash-separated, as the CLI states it. Join it with the
 * platform separator before touching the filesystem.
 */
export const MARKER_PATH = 'app/lib/navigation/app_router.dart';

/** Every `--kind` the CLI accepts, by the artifact it makes. */
export const KINDS = {
  'substate': ['value', 'search', 'table'],
  'action': ['sync', 'async', 'waiting'],
  'widget': ['field', 'choice', 'action', 'view', 'container'],
  'nav': ['push', 'replace', 'navigate'],
  'remove': ['substate', 'page', 'field', 'selector', 'action', 'model', 'widget', 'connector', 'service'],
  'rename': ['substate', 'page'],
} as const;

/** The values one `--kind` accepts, as a union. */
export type Kind<K extends keyof typeof KINDS> = (typeof KINDS)[K][number];

/**
 * The remedies `frx doctor --fix` can apply.
 *
 * The wire values the editor keys its quick-fixes on —
 * additive only, since an older extension has to keep
 * working against a newer CLI.
 */
export const FIX_IDS = ['build_runner', 'orphan', 'flow-docs', 'skills'] as const;

export type FixId = (typeof FIX_IDS)[number];

/**
 * What a non-zero `frx` exit means.
 *
 * FOUND is a check's answer rather than a failure: `doctor.ts`
 * reads it as findings. `scaffold.ts` offers an overwrite on a
 * FAILURE that says [OVERWRITE_HINT], and `artifact.ts` raises
 * a disambiguation picker on USAGE — sysexits.h values, as a
 * shell expects.
 */
export const EXIT = {
  found: 1,
  usage: 64,
  failure: 70,
} as const;

/**
 * The stderr line that marks an exit-70 refusal as a collision.
 *
 * FAILURE is every refusal — a missing package, an unknown
 * substate, a rolled-back changeset — and only this one is
 * answered by `--force`.
 */
export const OVERWRITE_HINT = 'Use --force to overwrite.';

/**
 * The commands that take `-b` — build_runner in the package
 * the command wrote to, after writing.
 *
 * The editor adds the flag to these and to no others; which
 * package, and how, is the CLI's.
 */
export const BUILD_COMMANDS = ['add-substate', 'add-page', 'add-field', 'add-model', 'add-retrofit', 'add-theme-extension', 'add-tabs', 'batch', 'remove', 'rename'] as const;

/**
 * The optional workspace members `add-package` creates.
 *
 * `dir` is the argument the command takes and the folder it
 * writes; `summary` is the CLI's own one-liner for it.
 */
export const PACKAGES = [
  { dir: 'models', summary: 'Shared freezed models and converters' },
  { dir: 'http_client', summary: 'Dio + Retrofit API clients and interceptors' },
  { dir: 'storage', summary: 'Key-value persistence behind BaseKeyValueStorage' },
] as const;

/** One optional package's directory, as a union. */
export type PackageDir = (typeof PACKAGES)[number]['dir'];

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
  ui: 'ui/lib',
  pages: 'ui/lib/pages',
  connectors: 'app/lib/connectors',
  redux: 'business/lib/redux',
  stateDir: 'models',
  pageSuffix: '_page.dart',
  connectorSuffix: '_page_connector.dart',
  widgetConnectorSuffix: '_connector.dart',
  stateSuffix: '_state.dart',
} as const;

/**
 * What a node of `frx graph --json` is — `NodeKind` in
 * graph_model.dart.
 *
 * `field` is never a node: the orphan list names one by the
 * same record every other orphan has.
 */
export const NODE_KINDS = ['substate', 'action', 'page', 'selector', 'service', 'persistor', 'consumer', 'field'] as const;

export type NodeKind = (typeof NODE_KINDS)[number];

/** How two nodes relate — `EdgeKind` in graph_model.dart. */
export const EDGE_KINDS = ['writes', 'dispatches', 'navigates', 'reads', 'restores', 'builds', 'waitsFor', 'uses'] as const;

export type EdgeKind = (typeof EDGE_KINDS)[number];

/**
 * The operations a writing command's `--json` changeset names,
 * as `operationOf` in write_report.dart decides them.
 *
 * Additive only, like the rest of the format: a consumer meets
 * an operation newer than itself by its name.
 */
export const CHANGE_OPS = ['create', 'overwrite', 'edit', 'delete', 'delete-directory', 'move'] as const;

export type ChangeOp = (typeof CHANGE_OPS)[number];

/**
 * What build_runner writes, by suffix — `isGenerated` in util/generated_files.dart.
 *
 * A change to one says nothing its source did not, so the
 * editor does not refresh on them.
 */
export const GENERATED_SUFFIXES = ['.freezed.dart', '.g.dart', '.g.theme.dart', '.gr.dart', '.gen.dart'] as const;

/**
 * What the CLI's `Casing` answers, for `naming.test.ts`.
 *
 * `naming.ts` re-implements the conversion because an
 * algorithm is not emittable as data. This is how the two
 * are held together: snake_case in, since that is what the
 * editor is ever handed.
 */
export const NAMING_CASES = [
  { input: 'my_profile', camel: 'myProfile', pascal: 'MyProfile', snake: 'my_profile' },
  { input: 'log_in', camel: 'logIn', pascal: 'LogIn', snake: 'log_in' },
  { input: 'a', camel: 'a', pascal: 'A', snake: 'a' },
  { input: 'theme', camel: 'theme', pascal: 'Theme', snake: 'theme' },
  { input: 'user2_fa', camel: 'user2Fa', pascal: 'User2Fa', snake: 'user2_fa' },
  { input: 'my__profile', camel: 'myProfile', pascal: 'MyProfile', snake: 'my_profile' },
  { input: 'log_in_with_email', camel: 'logInWithEmail', pascal: 'LogInWithEmail', snake: 'log_in_with_email' },
] as const;
