// The commands that need little more than a name: the single-file scaffolders
// (widget, connector, model, enum, service, retrofit client, theme extension)
// and the optional workspace packages.
import * as vscode from 'vscode';

import { KINDS, LAYOUT, PACKAGES, type Kind, type PackageDir } from '../generated/contract';

import type { App } from '../app';
import * as project from '../project';
import { create } from '../scaffold';
import * as ui from '../ui';

/**
 * How to run one single-file scaffolder: the CLI command plus what to ask and
 * what to follow it up with.
 *
 * A plain record, not a picker row. These used to be QuickPickItems in a
 * second-level "New…" menu, which is why seven capabilities had no command
 * identity at all — to create a widget you had to already know it hid behind a
 * submenu inside the overlay.
 */
interface ScaffoldSpec {
  cmd: string;
  /** Filename suffix of the file to open afterwards. */
  open: string;
  /** Offer a `--serializable` (fromJson/toJson) choice. */
  serializable?: boolean;
  /** Prompt for `--value` entries (enums). */
  values?: boolean;
  /** Prompt for `--kind`, then the `--dir` folder (widgets). */
  widget?: boolean;
}

/**
 * A `--kind` row for `add-widget`; mirrors the CLI's `WidgetKind`.
 *
 * The archetype is `value`, not `kind`: `QuickPickItem.kind` already means
 * separator-or-item to VSCode.
 */
interface KindPick extends vscode.QuickPickItem {
  value: string;
}

/**
 * The widget archetypes. Each decides what the widget takes in, which
 * primitive it wraps, and which states its previews enumerate — so it is asked
 * before the folder, whose suggestion depends on it.
 */
const WIDGET_BLURBS: Record<Kind<'widget'>, { label: string; description: string }> = {
  view: { label: '$(symbol-structure) View', description: 'draws a render model' },
  field: { label: '$(edit) Field', description: 'takes a FieldVm; wraps InputFormField' },
  choice: { label: '$(list-selection) Choice', description: 'takes a ChoiceVm; wraps ChoiceFormField' },
  action: { label: '$(play) Action', description: 'a labelled action; wraps Button' },
  container: { label: '$(layout) Container', description: 'wraps other widgets; takes a child' },
};

const WIDGET_KINDS: KindPick[] = KINDS.widget.map((value) => ({ value, ...WIDGET_BLURBS[value] }));

/** The single-file scaffolders, each with its own command identity. */
const SIMPLE_SCAFFOLDS = {
  widget: { cmd: 'add-widget', widget: true, open: '.dart' },
  connector: { cmd: 'add-connector', open: LAYOUT.widgetConnectorSuffix },
  model: { cmd: 'add-model', serializable: true, open: '.dart' },
  enum: { cmd: 'add-enum', values: true, open: '.dart' },
  service: { cmd: 'add-service', open: '.dart' },
  retrofit: { cmd: 'add-retrofit', open: '.dart' },
  themeExtension: { cmd: 'add-theme-extension', open: '.dart' },
} satisfies Record<string, ScaffoldSpec>;

/** Which single-file scaffolder to run — the key of [SIMPLE_SCAFFOLDS]. */
export type SimpleScaffold = keyof typeof SIMPLE_SCAFFOLDS;

/** Runs the single-file scaffolder named by `which`. */
export function addSimple(app: App, which: SimpleScaffold): Promise<void> {
  return runSimpleScaffold(app, SIMPLE_SCAFFOLDS[which]);
}

/** A "plain or with JSON?" row. */
interface SerializablePick extends vscode.QuickPickItem {
  serializable: boolean;
}

/** One row of the `add-package` picker. */
interface PackagePick extends vscode.QuickPickItem {
  // Not `kind`: `QuickPickItem` already declares one, typed `QuickPickItemKind`.
  pkg: PackageDir;
}

/**
 * The codicon each optional package reads as.
 *
 * The only part of the row that is the editor's: the directory and the blurb
 * come off `PackageKind`, the same way `KINDS` comes off each parser. It is a
 * `Record` over the union for the reason the `--kind` blurbs are — a fourth
 * package added in Dart stops this compiling until somebody picks its icon,
 * where the hand-kept list it replaces would have gone on offering three.
 */
const PACKAGE_ICONS: Record<PackageDir, string> = {
  models: '$(symbol-structure)',
  http_client: '$(cloud)',
  storage: '$(database)',
};

const PACKAGE_KINDS: PackagePick[] = PACKAGES.map((p) => ({
  pkg: p.dir,
  label: `${PACKAGE_ICONS[p.dir]} ${p.dir}`,
  description: p.summary,
}));

/**
 * Adds an optional workspace member.
 *
 * Surfaced because `add-model` and `add-retrofit` refuse when their package is
 * absent and name this command in the message — a refusal that pointed at
 * something the editor could not run would be a dead end.
 *
 * No file to open afterwards and no build_runner: the new member is not
 * resolved until `pub get` runs, which is what the closing message says.
 */
export async function addPackage(app: App): Promise<void> {
  const target = await project.resolveTarget(app.context);
  if (!target) return;

  const pick = await ui.pickOne('add package', 'Which workspace member?', PACKAGE_KINDS);
  if (pick === undefined) return;

  const written = await create({
    app,
    target,
    args: ['add-package', pick.pkg],
    title: `FRX: add-package ${pick.pkg}…`,
  });
  if (!written) return;

  // The CLI answers "already a member" with an empty changeset and exit 0, so
  // a result is not the same as a package having been created. Saying "added —
  // run pub get" there sends the user to re-resolve a workspace that did not
  // change. Read off the changeset rather than off the CLI's prose, which a
  // rewording would have turned silently false.
  if (written.plan.changes.length === 0) {
    vscode.window.showInformationMessage(
      `FRX: ${pick.pkg} is already a workspace member — nothing to do.`,
    );
    return;
  }

  vscode.window.showInformationMessage(
    `FRX: ${pick.pkg} added — run \`flutter pub get\` before using it.`,
  );
}

/** Runs a name-only scaffolder (with an optional serialization prompt for models). */
async function runSimpleScaffold(app: App, spec: ScaffoldSpec): Promise<void> {
  const target = await project.resolveTarget(app.context);
  if (!target) return;
  const { inv, targetDir } = target;

  const name = await ui.askName(spec.cmd, 'myThing');
  if (name === undefined) return;

  const base = [spec.cmd, name];
  if (spec.widget) {
    const kind = await ui.pickOne(name, 'What does it take in?', WIDGET_KINDS);
    if (kind === undefined) return;
    // `--dir` is required and open-ended, so it gets its own picker: existing
    // folders to choose from, a typed name to create one.
    const dir = await ui.pickDir(inv, targetDir, kind.value);
    if (dir === undefined) return;
    base.push('--kind', kind.value, '--dir', dir);
  }
  if (spec.values) {
    const values = await ui.askList({
      title: `${name}: values`,
      prompt: 'Comma-separated enum values (≥1), e.g. pending, running, done',
      placeHolder: 'pending, running, done',
      min: 1,
      tooFew: 'At least one value is required.',
      noun: 'value',
    });
    if (values === undefined) return;
    base.push(...values.flatMap((v) => ['--value', v]));
  }
  if (spec.serializable) {
    const pick = await ui.pickOne<SerializablePick>(name, 'Serialization', [
      { label: 'Plain', serializable: false },
      { label: 'With JSON (fromJson/toJson)', serializable: true },
    ]);
    if (pick === undefined) return;
    if (pick.serializable) base.push('--serializable');
  }
  // The refresh after it re-audits: a model/retrofit/theme creates a
  // missing-part doctor finding until codegen runs.
  await create({
    app,
    target,
    args: base,
    title: `FRX: ${spec.cmd} ${name}…`,
    overwrite: { prompt: `"${name}" already exists. Overwrite?`, subject: name },
    open: spec.open,
    did: `created ${name}`,
  });
}
