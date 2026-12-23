// The plan a rename or a removal shows before it touches disk: the files it
// touches, in the FRX panel, and what changes in each, in the editor's own view
// of several diffs — whose tab carries the two buttons that answer it.
//
// Nothing covers anything. A plan was once a preview under a modal, and a modal
// in VSCode is *application*-modal: the document it pointed at could not be
// scrolled until you had answered, so you saw what a rename would do only after
// agreeing to it. Then it was a markdown document of a table and raw diffs:
// eighteen files of absolute paths, one after another, in no colour. Both halves
// have something the platform draws better — a tree for the files, and
// `vscode.changes`, the view source control opens a commit in, for the text.
//
// **Apply and Discard are the tab's own toolbar** (`contributes.menus.editor/title`),
// gated on `frx.planTabActive`, and the section's title. They have no icon, and
// so are drawn as the words: ✓ and ✕ among the diff view's own glyphs did not say
// which plan they were about.
//
// **The editor does not apply the edits.** The CLI does, together with formatting,
// the derived docs and codegen; it recomputes them from disk, and what it did is
// compared with what was shown (`drift`). What is drawn here is that plan's text
// before and after — the second worked out from the CLI's diffs — on documents
// that belong to nobody's folder.
import * as fs from 'fs/promises';
import * as vscode from 'vscode';

import type { ChangeOp } from './generated/contract';
import { applyDiff, isGenerated, planFiles, planGroups, summarize } from './plan_files';
import type { PlanFile, PlanGroup } from './plan_files';
import type { WritePlan } from './queries';

/** What to say above the files. */
export interface PlanHeading {
  /** e.g. `Rename "theme" to "appTheme"`. */
  title: string;
  /** What the CLI warned about — a tab shell's orphaned children — one per line. */
  warnings?: readonly string[];
}

/** The scheme of a plan's documents: `frx-plan:/business/lib/x.dart?3.after`. */
const SCHEME = 'frx-plan';

/** The context key the Apply and Discard entries of a tab are gated on. */
const PLAN_TAB_ACTIVE = 'frx.planTabActive';

/** The context key the Plan section is shown by. */
const PLAN_PENDING = 'frx.planPending';

/** How long a closed plan tab waits for the open of a move before it is a No. */
const MOVE_GRACE_MS = 100;

/** Past this many rows, a group opens closed: the headings are what is read first. */
const OPEN_ROWS = 16;

/** One file with the documents its diff compares; a side a file lacks is undefined. */
interface Shown {
  file: PlanFile;
  before?: vscode.Uri;
  after?: vscode.Uri;
}

/** The plan currently waiting for an answer, if any. */
interface Pending {
  /** Which plan: a plan's documents are its own, by this number. */
  seq: number;
  heading: PlanHeading;
  shown: Shown[];
  /** Answer it, then close its tabs and drop its documents. Idempotent. */
  settle: (go: boolean) => void;
}

let pending: Pending | null = null;
let planSeq = 0;

/** The text of the waiting plan's documents, by URI. */
const texts = new Map<string, string>();
const changed = new vscode.EventEmitter<void>();

/** A row of the Plan section: a group, or a file of one. */
export class PlanItem extends vscode.TreeItem {
  children?: PlanItem[];
}

let view: vscode.TreeView<PlanItem> | undefined;

/** The Plan section and the documents a plan is shown in — once, when the extension starts. */
export function registerPlan(): vscode.Disposable[] {
  view = vscode.window.createTreeView('frx.plan', {
    treeDataProvider: {
      onDidChangeTreeData: changed.event,
      getTreeItem: (item: PlanItem) => item,
      getChildren: (item?: PlanItem) => (item ? (item.children ?? []) : rows()),
      getParent: () => undefined,
    },
  });
  // A tab left by the window before this one: its documents went with that one.
  void vscode.window.tabGroups.close(tabsOf(showsPlan, null));
  return [
    view,
    vscode.workspace.registerTextDocumentContentProvider(SCHEME, {
      provideTextDocumentContent: (uri) => texts.get(uri.toString()) ?? '',
    }),
  ];
}

/**
 * Show [plan], and wait for the answer.
 *
 * Three things end the wait and nothing else does: Apply, Discard, and closing
 * the plan's tab, which is a No. Moving to another tab does **not**: opening a
 * file the plan names is the reading the plan is for. Nor does dragging the tab
 * to another group, which closes it only to open it again there. Asking a new
 * plan ends it too — as a No, since it is no longer the one on screen — and does
 * so before the new one is shown, so there is no moment in which Apply would
 * carry out the previous one.
 *
 * While the answer is outstanding a status-bar chip says so, because the tab can
 * be behind another and the panel shut. The chip **shows the plan** rather than
 * applying it: there is no way to apply that does not go past the plan.
 *
 * @param root the project, which the files are named from
 */
export function askWithPlan(
  root: string,
  plan: WritePlan,
  heading: PlanHeading,
  question: string,
): Promise<boolean> {
  pending?.settle(false);
  const seq = planSeq++;

  return new Promise<boolean>((resolve) => {
    const chip = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 99);
    chip.text = `$(edit) FRX: ${chipLabel(question)}`;
    chip.tooltip = `${summarize(plan.changes)} — click to show the plan`;
    chip.command = 'frx.planShow';
    chip.show();

    const subs: vscode.Disposable[] = [chip];
    let settled = false;
    const settle = (go: boolean): void => {
      if (settled) return;
      settled = true;
      if (pending === mine) {
        pending = null;
        void setContext(PLAN_PENDING, false);
        changed.fire();
      }
      // An answered plan's tabs would go on offering to apply it.
      retire(mine);
      for (const d of subs) d.dispose();
      void setContext(PLAN_TAB_ACTIVE, false);
      resolve(go);
    };

    subs.push(
      vscode.window.tabGroups.onDidChangeTabs((e) => {
        // Closing the tab is a No; moving it to another group is not, and is
        // reported as a close in one group and an open in the other. So a
        // close counts only once no tab shows the plan, and after a moment
        // for the open to arrive — VSCode opens in the target group first,
        // but nothing promises the order the two events are delivered in.
        if (e.closed.some((t) => isPlanTab(t, seq)) && !tabsOf(isPlanTab, seq).length) {
          setTimeout(() => {
            if (!tabsOf(isPlanTab, seq).length) settle(false);
          }, MOVE_GRACE_MS);
        }
        syncContext(seq);
      }),
      vscode.window.tabGroups.onDidChangeTabGroups(() => syncContext(seq)),
    );
    // Pending from the first moment, so a plan asked for while this one is
    // still being read retires it rather than leaving it waiting unseen.
    const mine: Pending = { seq, heading, shown: [], settle };
    pending = mine;

    void (async () => {
      const shown = await Promise.all(planFiles(plan.changes, root).map((file) => load(file, seq)));
      if (settled) return forget(shown);
      mine.shown = shown;
      await setContext(PLAN_PENDING, true);
      announce(mine);
      changed.fire();
      await open(mine);
      // Superseded while it was opening: what just appeared is an answered
      // plan's, and goes the way its settle already sent the rest.
      if (settled) retire(mine);
      else syncContext(seq);
    })();
  });
}

/** Apply — carry out the pending plan. */
export function applyPending(): void {
  pending?.settle(true);
}

/** Discard — answer No; nothing is written. */
export function discardPending(): void {
  pending?.settle(false);
}

/** Bring the pending plan back in front — what the status-bar chip does. */
export async function showPending(): Promise<void> {
  if (pending) await open(pending);
}

/**
 * The documents of one file's diff.
 *
 * Both sides are the plan's own copies, the text as it was when the plan was
 * read. Named from the project's root, because the diff view heads each file
 * with its whole path, and an absolute one is mostly somebody's home folder.
 */
async function load(file: PlanFile, seq: number): Promise<Shown> {
  const shown: Shown = { file };
  if (file.op === 'delete-directory') return shown;
  const at = (rel: string, side: string) =>
    vscode.Uri.from({ scheme: SCHEME, path: '/' + rel, query: `${seq}.${side}` });
  const before = file.op === 'create' ? null : await fs.readFile(file.disk, 'utf8').catch(() => null);
  if (before !== null) {
    shown.before = at(file.from ?? file.path, 'before');
    texts.set(shown.before.toString(), before);
  }
  if (file.op === 'delete') return shown;
  let after: string | null = before ?? '';
  for (const diff of file.diffs) after = after === null ? null : applyDiff(after, diff);
  shown.after = at(file.path, 'after');
  // A diff that does not fit is shown as the CLI wrote it, never as no change.
  texts.set(shown.after.toString(), after ?? file.diffs.join('\n'));
  return shown;
}

/** Show the plan's files in the panel, and their changes in the editor. */
async function open(plan: Pending): Promise<void> {
  // The section exists from the context key on, which the workbench gets to in
  // its own time; a panel that cannot be shown is no reason not to show the text.
  const first = rows()[0];
  if (first) await Promise.resolve(view?.reveal(first, { focus: false, select: false })).catch(() => undefined);

  // In the panel's order, so the two are read side by side.
  const of = new Map(plan.shown.map((s) => [s.file, s]));
  const listed = planGroups(plan.shown.map((s) => s.file)).flatMap((g) => g.files.map((f) => of.get(f)!));
  const readable = listed.filter((s) => s.before || s.after);
  // What build_runner writes is thousands of lines nobody reads; it is in the
  // panel. Unless there is nothing else: then it is the plan.
  const written = readable.filter((s) => !isGenerated(s.file));
  const docs = written.length ? written : readable;
  if (!docs.length) return;
  await vscode.commands.executeCommand(
    'vscode.changes',
    plan.heading.title,
    docs.map((s) => [vscode.Uri.file(s.file.disk), s.before, s.after]),
  );
  // Out of preview: the next file opened would take the tab, and closing it is a No.
  await vscode.commands.executeCommand('workbench.action.keepEditor');
}

/**
 * The section's title, and what is said over its files: that the plan waits, and
 * what the CLI warned about. What the plan is, its tab says.
 *
 * A warning goes here and not on a row: a row is one line cut at the panel's
 * width, and "…still names LogInRoute, which this removes" was cut at the path it
 * starts with. This wraps — once a path in it can ([breakable]).
 */
function announce(plan: Pending): void {
  if (!view) return;
  const n = plan.shown.length;
  view.title = `Plan: ${n} file${n === 1 ? '' : 's'}`;
  // One paragraph, whatever it is joined with; the mark is what parts them.
  view.message = [
    'Nothing is written until you press Apply.',
    ...(plan.heading.warnings ?? []).map((w) => w.trim()).filter(Boolean).map((w) => `⚠ ${breakable(w)}`),
  ].join(' ');
}

/**
 * [text] with places to wrap in its paths, and at the humps of a name too long for
 * the panel, marked by a zero-width space. The view breaks a message at spaces
 * alone, and one path wider than the panel took the whole message past its edge.
 */
const breakable = (text: string): string =>
  text
    .replace(/[/_](?=\w)/g, '$&\u200b')
    .replace(/[A-Za-z0-9]{21,}/g, (name) => name.replace(/[a-z0-9](?=[A-Z])/g, '$&\u200b'));

/** The section's rows: the files, by what happens to them. */
function rows(): PlanItem[] {
  if (!pending) return [];
  const of = new Map(pending.shown.map((s) => [s.file, s]));
  let open = 0;
  return planGroups(pending.shown.map((s) => s.file)).map((group) => {
    open += group.files.length;
    return groupItem(group, open <= OPEN_ROWS, of, pending!.seq);
  });
}

function groupItem(group: PlanGroup, expanded: boolean, of: Map<PlanFile, Shown>, seq: number): PlanItem {
  const item = new PlanItem(
    group.title,
    expanded ? vscode.TreeItemCollapsibleState.Expanded : vscode.TreeItemCollapsibleState.Collapsed,
  );
  // By plan: VSCode keeps a row open or shut by its id, across the plans too.
  item.id = `${seq}/${group.title}`;
  item.description = String(group.files.length);
  item.accessibilityInformation = { label: `${group.title}, ${group.files.length}` };
  const [icon, color] = (MARK as Partial<Record<string, [string, string]>>)[group.op] ?? ['file', 'foreground'];
  item.iconPath = new vscode.ThemeIcon(icon, new vscode.ThemeColor(color));
  item.children = group.files.map((file) => fileItem(of.get(file)!, seq));
  return item;
}

/** Where a file is, by what tells it from its neighbours: a package's `lib/` says nothing. */
const placeOf = (file: string): string => file.split('/').slice(1, -1).join('/').replace(/^lib(\/|$)/, '');

/** The marks source control puts on the same things. */
const MARK: Record<ChangeOp, [string, string]> = {
  move: ['diff-renamed', 'gitDecoration.renamedResourceForeground'],
  edit: ['diff-modified', 'gitDecoration.modifiedResourceForeground'],
  create: ['diff-added', 'gitDecoration.addedResourceForeground'],
  overwrite: ['diff-modified', 'gitDecoration.modifiedResourceForeground'],
  delete: ['diff-removed', 'gitDecoration.deletedResourceForeground'],
  'delete-directory': ['folder', 'gitDecoration.deletedResourceForeground'],
};

/**
 * One file: its name, and then what there is to know of it, shortest first — a
 * row is as wide as the panel, and what does not fit is cut from the end. The
 * whole of it is in the tooltip.
 */
function fileItem({ file, before, after }: Shown, seq: number): PlanItem {
  const slash = file.path.lastIndexOf('/');
  const name = file.path.slice(slash + 1);
  const item = new PlanItem(name, vscode.TreeItemCollapsibleState.None);
  item.id = `${seq}/${file.op}/${file.path}`;
  const lines = file.lines ? `${file.lines} line${file.lines === 1 ? '' : 's'}` : '';
  const was = file.from?.split('/').pop();
  item.description = [
    lines,
    was === undefined ? placeOf(file.path) : was === name ? `from ${placeOf(file.from!)}` : `was ${was}`,
  ].filter(Boolean).join(' · ');
  item.tooltip = [file.from ? `${file.from}\n→ ${file.path}` : file.path, lines && `${lines} changed`].filter(Boolean).join('\n');
  item.accessibilityInformation = { label: `${name}, ${item.description}` };
  if (before && after) {
    item.command = { command: 'vscode.diff', title: 'Show the change', arguments: [before, after, name, { preview: true }] };
  } else if (before ?? after) {
    item.command = { command: 'vscode.open', title: 'Show the file', arguments: [before ?? after, { preview: true }] };
  }
  return item;
}

/** Whether [uri] is a document of plan [seq], or of any plan when that is null. */
const isPlanDoc = (uri: vscode.Uri | undefined, seq: number | null): boolean =>
  uri?.scheme === SCHEME && (seq === null || uri.query.startsWith(`${seq}.`));

/**
 * Whether [tab] is the one showing the whole of plan [seq].
 *
 * Read by shape: VSCode gives a tab of several diffs an input listing them, but
 * its class is not in the published API.
 */
function isPlanTab(tab: vscode.Tab, seq: number | null): boolean {
  const diffs = (tab.input as { textDiffs?: { original?: vscode.Uri; modified?: vscode.Uri }[] } | undefined)?.textDiffs;
  return !!diffs?.some((d) => isPlanDoc(d.original, seq) || isPlanDoc(d.modified, seq));
}

/** Whether [tab] shows plan [seq], whole or one file of it. */
function showsPlan(tab: vscode.Tab, seq: number | null): boolean {
  const input: unknown = tab.input;
  if (input instanceof vscode.TabInputTextDiff) return isPlanDoc(input.modified, seq);
  if (input instanceof vscode.TabInputText) return isPlanDoc(input.uri, seq);
  return isPlanTab(tab, seq);
}

/** The open tabs of plan [seq] that [match] says yes to. */
const tabsOf = (match: typeof showsPlan, seq: number | null): vscode.Tab[] =>
  vscode.window.tabGroups.all.flatMap((group) => group.tabs.filter((tab) => match(tab, seq)));

/** Raise the gate exactly while a tab of the plan is the active one. */
function syncContext(seq: number): void {
  const active = vscode.window.tabGroups.activeTabGroup?.activeTab;
  void setContext(PLAN_TAB_ACTIVE, !!active && showsPlan(active, seq));
}

const setContext = (key: string, value: boolean): Thenable<unknown> =>
  vscode.commands.executeCommand('setContext', key, value);

/**
 * Close an answered plan's tabs, then drop its documents — in that order, so the
 * text never goes out from under an open editor. Best-effort: the plan has been
 * answered by now, and failing to tidy up after it is not a reason to report that
 * it went wrong.
 */
function retire(plan: Pending): void {
  const tabs = tabsOf(showsPlan, plan.seq);
  void Promise.resolve(tabs.length ? vscode.window.tabGroups.close(tabs) : true)
    .catch(() => undefined)
    .then(() => forget(plan.shown));
}

function forget(shown: readonly Shown[]): void {
  for (const { before, after } of shown) {
    if (before) texts.delete(before.toString());
    if (after) texts.delete(after.toString());
  }
}

/**
 * The chip's text: the question without its question mark, and without whatever
 * a caller added after it (`remove` explains what removal means in a second
 * sentence, which is too long for a status bar).
 */
function chipLabel(question: string): string {
  return question.split('?')[0].trim();
}
