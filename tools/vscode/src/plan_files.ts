// A writing command's changeset as a reader meets it: one entry per file, by its
// place in the project, with its text before and after — and in words, for the
// panel, the status bar and the closing message. Pure: what shows it and waits
// for the answer is plan_view.ts.
import * as path from 'path';

import type { ChangeOp } from './generated/contract';
import type { PlanChange } from './queries';

/** One file of a plan. */
export interface PlanFile {
  op: ChangeOp;
  /** Where it ends up, from the project's root, with `/` on every platform. */
  path: string;
  /** Where a move takes it from. */
  from?: string;
  /** The file on disk now; for a new one, where it will be. */
  disk: string;
  /** Every edit to it, as the CLI's unified diffs. */
  diffs: string[];
  /** How many lines those edits touch. */
  lines: number;
}

/** Files that belong together: what happens to them, and where. */
export interface PlanGroup {
  title: string;
  op: ChangeOp;
  files: PlanFile[];
}

/** Whether build_runner writes it — nothing to read in it, before or after. */
export const isGenerated = (file: PlanFile): boolean => /\.(g|freezed|gr|config|mocks)\.dart$/.test(file.path);

/**
 * [changes], one entry per file.
 *
 * The CLI edits a file and then moves it, which are two changes: shown as two,
 * a slice's state class appeared under "edited" at a path it was about to leave,
 * and again under "moved" with nothing said of the edit.
 */
export function planFiles(changes: readonly PlanChange[], root: string): PlanFile[] {
  const at = (file: string) => path.relative(root, file).split(path.sep).join('/');
  const moves = new Map(changes.filter((c) => c.op === 'move' && c.from).map((c) => [c.from!, c]));
  const files = new Map<string, PlanFile>();
  for (const c of changes) {
    const move = c.op === 'edit' ? moves.get(c.path) : undefined;
    const final = move ?? c;
    let file = files.get(final.path);
    if (!file) {
      file = { op: final.op, path: at(final.path), disk: final.from ?? final.path, diffs: [], lines: 0 };
      if (final.from) file.from = at(final.from);
      files.set(final.path, file);
    }
    if (c.diff?.trim()) {
      file.diffs.push(c.diff);
      file.lines += touched(c.diff);
    }
  }
  return [...files.values()];
}

/** How many lines [diff] touches: a line changed is one, not one out and one in. */
function touched(diff: string): number {
  let lines = 0;
  for (const hunk of hunksOf(diff)) {
    lines += Math.max(
      hunk.lines.filter((l) => l[0] === '-').length,
      hunk.lines.filter((l) => l[0] === '+').length,
    );
  }
  return lines;
}

interface Hunk {
  /** The first line it covers in the text before, counted from 0. */
  start: number;
  lines: string[];
}

function hunksOf(diff: string): Hunk[] {
  const hunks: Hunk[] = [];
  for (const line of diff.split('\n')) {
    const head = /^@@ -(\d+)(?:,(\d+))? \+\d+(?:,\d+)? @@/.exec(line);
    // `-0,0` is a file that was not there; a hunk of no lines sits after the one named.
    if (head) hunks.push({ start: head[2] === '0' ? Number(head[1]) : Number(head[1]) - 1, lines: [] });
    else if (hunks.length && /^[ +-]/.test(line)) hunks.at(-1)!.lines.push(line);
  }
  return hunks;
}

/**
 * [text] with [diff] applied, or null when it does not fit — the file changed
 * since the plan was read.
 *
 * The CLI says what changes as a diff and nothing says the result, which is what
 * the editor's own diff view compares against.
 */
export function applyDiff(text: string, diff: string): string | null {
  const before = text.split('\n');
  const after: string[] = [];
  let at = 0;
  for (const hunk of hunksOf(diff)) {
    if (hunk.start < at || hunk.start > before.length) return null;
    after.push(...before.slice(at, hunk.start));
    at = hunk.start;
    for (const line of hunk.lines) {
      const said = line.slice(1);
      if (line[0] !== '+') {
        // A CRLF file: the diff may or may not carry the `\r`.
        if (before[at]?.replace(/\r$/, '') !== said.replace(/\r$/, '')) return null;
        if (line[0] === ' ') after.push(before[at]);
        at++;
      } else {
        after.push(said);
      }
    }
  }
  return [...after, ...before.slice(at)].join('\n');
}

/** How each operation is headed, in the order a reader takes them in. */
const HEADED: Record<ChangeOp, string> = {
  move: 'Moved',
  edit: 'Edited',
  create: 'Created',
  overwrite: 'Overwritten',
  delete: 'Deleted',
  'delete-directory': 'Folders deleted',
};

/**
 * [files] by what happens to them, the edits by package: a rename edits a
 * dozen files, and which package they are in is the first thing worth knowing.
 */
export function planGroups(files: readonly PlanFile[]): PlanGroup[] {
  const order = Object.keys(HEADED);
  const rank = (op: string) => (order.includes(op) ? order.indexOf(op) : order.length);
  const groups = new Map<string, PlanGroup>();
  for (const file of files) {
    const said: string = (HEADED as Partial<Record<string, string>>)[file.op] ?? file.op;
    const top = file.path.includes('/') ? file.path.split('/')[0] : 'the project';
    const title = file.op === 'edit' ? `${said} in ${top}` : said;
    const group = groups.get(title);
    if (group) group.files.push(file);
    else groups.set(title, { title, op: file.op, files: [file] });
  }
  return [...groups.values()].sort((a, b) => rank(a.op) - rank(b.op));
}

/**
 * How each operation reads, singular and plural.
 *
 * Spelled out rather than pluralised by rule, because the rule gets
 * `delete-directory` wrong. A `Record` over the generated operations, so one the
 * CLI adds stops this compiling until it reads; one newer than this build — the
 * format is additive, and an old extension meets a new CLI — falls back to its
 * own name rather than to a mangling of it.
 */
const LABEL: Record<ChangeOp, [string, string]> = {
  create: ['file created', 'files created'],
  overwrite: ['file overwritten', 'files overwritten'],
  edit: ['file edited', 'files edited'],
  delete: ['file deleted', 'files deleted'],
  'delete-directory': ['folder deleted', 'folders deleted'],
  move: ['file moved', 'files moved'],
};

/** `8 files edited · 2 files moved`. */
export function summarize(changes: readonly { op: string }[]): string {
  if (!changes.length) return 'Nothing to do';
  return [...Map.groupBy(changes, (c) => c.op)]
    .map(([op, of]) => {
      const label = (LABEL as Partial<Record<string, [string, string]>>)[op];
      return `${of.length} ${label ? label[of.length === 1 ? 0 : 1] : op}`;
    })
    .join(' · ');
}

/**
 * How the changeset that was applied differs from the one that was shown, or
 * null when they match.
 *
 * The two are separate derivations: the CLI recomputes from disk on the apply
 * run rather than replaying the preview, and the buttons live on a tab you can
 * leave open — so the tree can move between reading a plan and accepting it.
 * Compared by address and operation rather than by diff: a diff differing while
 * the file set is identical is the same set of edits over changed neighbouring
 * lines, which is what re-derivation is *for*.
 */
export function drift(shown: PlanChange[], applied: PlanChange[]): string | null {
  const key = (c: PlanChange) => `${c.op}\t${c.from ?? ''}\t${c.path}`;
  const a = [...shown.map(key)].sort().join('\n');
  const b = [...applied.map(key)].sort().join('\n');
  if (a === b) return null;
  return `${summarize(applied)}, where the plan showed ${summarize(shown)}`;
}
