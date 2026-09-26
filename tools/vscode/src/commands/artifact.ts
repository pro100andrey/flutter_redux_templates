// The artifact lifecycle commands: rename a substate/page, and remove any
// artifact (files, classes, and every wiring reference).
//
// **Both always preview.** That is the risk grading as a rule: destructive
// operations always show a plan, creative ones never do. The plan opens as a
// markdown document beside the code and answers itself: ✓ Apply and ✕ Discard
// are on that tab's own toolbar (see plan_view.ts). Nothing covers the plan while
// you decide, which is the whole of what the modal got wrong.
//
// The document is built from the CLI's **machine** plan (`--json`), not by
// re-parsing the human report: rendering a table needs the plan as data.
//
// **Apply runs with `--json` too, and the two changesets are compared.** The CLI
// recomputes from disk rather than replaying the preview, and the answer can now
// wait as long as you like — so the tree may move in between. It is checked
// rather than prevented: `--apply` derives correct edits for the tree as it
// stands, and its pre-flight plus atomic rollback already cover the dangerous
// cases. What is left is that what ran might not be what you read, and that gets
// said out loud instead of being smoothed over.
import * as vscode from 'vscode';

import type { App } from '../app';
import * as cursor from '../cursor';
import * as frx from '../frx';
import * as plan from '../plan_view';
import * as project from '../project';
import * as queries from '../queries';
import { buildFlag, logWarnings } from '../scaffold';
import * as ui from '../ui';
import { ARTIFACT_KINDS } from '../ui';
import type { ArtifactKind } from '../ui';
import { EXIT } from '../generated/contract';

/** What each kind means, for the disambiguation rows. */
const KIND_BLURB: Record<ArtifactKind, string> = {
  substate: 'the AppState slice and its selectors',
  page: 'the page, its connector and the route',
  field: 'the state field, its selector getter and its setter action',
  selector: 'the computed getter on the Select<Substate> facade',
  action: 'the ReduxAction file under its substate',
  model: 'the model or enum, with its generated siblings',
  widget: 'the widget file',
  connector: 'the standalone StoreConnector',
  service: 'the service folder and its dispatcher',
};

/**
 * The kinds offered by an exit-64 ambiguity from `remove`, or `[]` when the
 * message was not one — which is how a real usage error is told apart.
 *
 * Keyed on the `Disambiguate with --kind a|b` clause, not on the kind words
 * anywhere in the text. Both ambiguity messages the CLI emits end in that clause
 * and nothing else does, and the looser reading was wrong in a way that
 * mattered: the refusal for a page's connector *also* names two kinds and *also*
 * says `--kind`, so it raised a picker offering `connector` — the one answer the
 * CLI had just explained it will never accept. It is a redirect to read, not a
 * fork to choose from.
 */
export function ambiguousKinds(stderr: string): ArtifactKind[] {
  const clause = /Disambiguate with --kind ([a-z|]+)/.exec(stderr);
  if (!clause) return [];
  const offered = new Set(clause[1].split('|'));
  // Ordered by ARTIFACT_KINDS rather than by the message, so the picker reads
  // the same way whichever two kinds collided.
  return ARTIFACT_KINDS.filter((k) => offered.has(k));
}

/**
 * What the entry points hand these commands. A tree item carries
 * `frxName`/`frxKind`; the F2 rename provider carries `name`/`newName`/`kind`;
 * the palette and the editor context menu pass nothing.
 *
 * There is no marker for *which* of those two it was. There used to be, unused:
 * the entry points that pass nothing are answered the same way — the cursor
 * first, the picker second — so the origin never decided anything.
 */
export interface ArtifactArg {
  frxName?: string;
  frxKind?: ArtifactKind;
  /** A tree row's project — see `FrxTreeItem.frxRoot`. */
  frxRoot?: string;
  name?: string;
  newName?: string;
  kind?: string;
}

/**
 * Remove an artifact: preview the plan, confirm, then apply.
 *
 * The picker lists the substates and pages of the app's graph; every other
 * kind is reached by typing its name, which is why the CLI auto-detects.
 */
export async function removeArtifact(app: App, arg?: ArtifactArg): Promise<void> {
  // A tree row names its own project; anything else acts on the usual one.
  const target = await project.resolveTarget(app.context, arg?.frxRoot);
  if (!target) return;
  const { targetDir } = target;

  let name = arg?.frxName;
  let kind: string | undefined = arg?.frxKind;
  if (!name) {
    const picked = await ui.pickArtifact(await app.graph(target), 'Remove — pick, or type any artifact name');
    if (!picked) return;
    name = picked.name;
    kind = picked.kind ?? kind; // picked from a group → we already know which
  }

  const base = ['remove', name, '--root', targetDir];
  if (kind) base.push('--kind', kind);

  await previewAndApply(app, target, {
    base,
    heading: `Remove "${name}"`,
    question: `Remove "${name}"? This deletes its files and unwires it.`,
    did: `removed "${name}"`,
    // Ambiguous — the name matches more than one kind. `remove` exits 64 for
    // this, but 64 is also the generic usage code, so the kinds are read out of
    // the message: if it does not name them, this was a real usage error and is
    // reported like any other failure.
    //
    // Read rather than hardcoded because the CLI's kind list is no longer two.
    // The two shapes it emits — "is both a substate and a page" and "matches N
    // kinds (a, b)" — are both covered; a list the extension kept instead would
    // be the third copy of that inventory, and the second one to drift.
    onUsage: kind
      ? undefined
      : async (stderr) => {
          const kinds = ambiguousKinds(stderr);
          if (kinds.length < 2) return false;
          const pick = await vscode.window.showQuickPick<vscode.QuickPickItem & { label: ArtifactKind }>(
            kinds.map((k) => ({ label: k, description: KIND_BLURB[k] })),
            {
              title: `FRX — "${name}" matches ${kinds.length} kinds`,
              placeHolder: 'Which to remove?',
            },
          );
          if (pick) await removeArtifact(app, { frxName: name, frxKind: pick.label, frxRoot: targetDir });
          return true;
        },
  });
}

/**
 * Rename a substate or page — files, classes, and every wiring reference.
 * Every path previews the plan and confirms before applying.
 *
 * With no name given — the palette and the editor context menu — **the symbol
 * under the cursor is tried first**, through the same resolver the F2 provider
 * uses. Right-clicking a state class used to discard the cursor and offer you
 * every substate and page in the project. On a symbol frx does not own (or with
 * no Dart editor open) it falls back to that picker, which is still the right
 * answer for the palette.
 */
export async function renameArtifact(app: App, arg?: ArtifactArg): Promise<void> {
  const target = await project.resolveTarget(app.context, arg?.frxRoot);
  if (!target) return;
  const { targetDir } = target;

  let kind: string | undefined = arg?.kind ?? arg?.frxKind;
  let oldName = arg?.name ?? arg?.frxName;
  if (!oldName) {
    const atCursor = await cursor.artifactAtActiveCursor(app.context);
    if (atCursor) {
      oldName = atCursor.name;
      kind = atCursor.kind;
    }
  }
  if (!oldName) {
    const picked = await ui.pickArtifact(await app.graph(target), 'Rename — current substate or page');
    if (!picked) return;
    oldName = picked.name;
    kind = picked.kind ?? kind; // picked from a group → we already know which
  }
  let newName = arg?.newName;
  if (!newName) {
    newName = await ui.askName(`Rename "${oldName}" → new name`, 'myNewName');
    if (newName === undefined) return;
  }
  if (newName === oldName) return; // no-op

  const base = ['rename', oldName, newName, '--root', targetDir];
  if (kind) base.push('--kind', kind);

  // A rename moves files and rewrites references across packages — the plan
  // shows exactly what it will touch instead of applying it sight-unseen: files
  // moved, stale generated files dropped, and every file whose references change.
  await previewAndApply(app, target, {
    base,
    heading: `Rename "${oldName}" → "${newName}"`,
    question: `Rename "${oldName}" → "${newName}"?`,
    did: `renamed "${oldName}" → "${newName}"`,
  });
}

/** What differs between a rename and a removal, for [previewAndApply]. */
interface Destructive {
  /** The command, its operands and `--root` — no `--json`, `--apply` or `-b`. */
  base: string[];
  /** The plan document's title, and what the progress says: `Remove "x"`. */
  heading: string;
  /** What the status chip asks while the plan waits. */
  question: string;
  /** What was done, for the closing message: `removed "x"`. */
  did: string;
  /**
   * Given a preview that exited 64 before it is reported; true when it took
   * over from there — a removal's kind picker.
   */
  onUsage?: (stderr: string) => Promise<boolean>;
}

/**
 * Preview → plan → confirm → apply: the one pipeline behind both destructive
 * commands. What differs between them is [Destructive].
 *
 * The preview runs without `--apply`, so it writes nothing and emits the
 * changeset; the apply runs `--json` too, so what ran can be compared with what
 * was shown (see [reportApplied]).
 */
async function previewAndApply(app: App, target: project.Target, d: Destructive): Promise<void> {
  const { inv, targetDir } = target;
  // Quiet: the changeset is shown as a plan, not read off the channel.
  const preview = await frx.runWithProgress(
    `FRX: planning — ${d.heading}…`,
    inv,
    [...d.base, '--json'],
    targetDir,
    { quiet: true },
  );
  if (preview.code === EXIT.usage && (await d.onUsage?.(preview.stderr))) return;
  // Not found (exit 70) or another failure — surface the message, don't confirm.
  if (preview.code !== 0) {
    frx.output().show(true);
    const msg = (preview.stderr || preview.stdout || '').trim().split('\n').pop();
    vscode.window.showWarningMessage(`FRX: ${msg || `nothing to do for ${d.heading}.`}`);
    return;
  }
  const planned = queries.parseWritePlan(preview.stdout);
  if (!planned) return ui.fail(preview);

  // The document carries the plan and what the CLI warned about — a tab
  // shell's children left in place — from the report, or from stderr when the
  // CLI is older than the report's `warnings`. The chip only asks.
  const go = await plan.askWithPlan(
    app.context,
    planned,
    { title: d.heading, warnings: planned.warnings ?? preview.stderr.split('\n') },
    d.question,
  );
  if (!go) return;

  // The build is decided the way every writing command decides it; the CLI's
  // runs the right build for the change (a page removal needs clean+build).
  // Cancelling that question cancels the apply.
  const build = await buildFlag(app, d.base[0], targetDir);
  if (!build) return;
  const applyArgs = [...d.base, '--apply', '--json', ...build];
  // Quiet, like the preview: stdout is the applied changeset — kilobytes of
  // JSON on one line — which is compared, not read off the channel.
  // build_runner's log comes on stderr, which is shown.
  const res = await frx.runWithProgress(`FRX: ${d.heading}…`, inv, applyArgs, targetDir, { quiet: true });
  // A build that fails after the apply exits non-zero over an applied
  // changeset: the change happened, and is reported with the failure.
  const applied = queries.parseWritePlan(res.stdout);
  if (res.code !== 0 && !applied?.applied) return ui.fail(res);
  reportApplied(applied, planned, d.did, res.code === 0);
  app.refresh();
}

/**
 * Say what was done — and, when it was not what the plan showed, say that too.
 *
 * `--json` is what makes the comparison possible and is also what suppresses the
 * CLI's own closing line (`rename_command.dart` prints it only when not in
 * machine mode), so the channel gets that line from here instead: a log that goes
 * quiet the moment the editor starts reading a command's output is a worse trade
 * than writing one sentence.
 */
function reportApplied(
  applied: queries.WritePlan | null,
  shown: queries.WritePlan,
  did: string,
  built: boolean,
): void {
  frx.output().appendLine(`✓ FRX: ${did}. Run \`dart analyze\` to confirm nothing dangles.`);
  // The plan showed them before the answer; the closing message only counts.
  const warned = logWarnings(applied?.warnings);

  const changed = applied && plan.drift(shown.changes, applied.changes);
  const also = [
    changed ? `the tree changed since the plan: ${changed}` : null,
    built ? null : 'build_runner failed',
    warned ? `${warned} warning${warned === 1 ? '' : 's'} — see the FRX output` : null,
  ].filter(Boolean);
  if (also.length === 0) {
    vscode.window.showInformationMessage(`FRX: ${did}.`);
    return;
  }
  void vscode.window
    .showWarningMessage(`FRX: ${did} — ${also.join('; ')}.`, 'Show output')
    .then((pick) => {
      if (pick) frx.output().show(true);
    });
}
