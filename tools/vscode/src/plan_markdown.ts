// A writing command's changeset as words: the markdown document a plan is shown
// as, its one-line summary, and how an applied changeset differs from a planned
// one. Pure but for `Uri.file`; what asks about the plan is plan_view.ts.
import * as path from 'path';
import * as vscode from 'vscode';

import type { ChangeOp } from './generated/contract';
import type { PlanChange, WritePlan } from './queries';

/** What to write above the table. */
export interface PlanHeading {
  /** e.g. `Rename "theme" → "appTheme"`. */
  title: string;
  /** What the CLI warned about — a tab shell's orphaned children — one per line. */
  warnings?: readonly string[];
}

/**
 * Render [plan] as a markdown document.
 *
 * Pure, so the shape is testable without an editor. Paths land in a monospace
 * table and are links into the files they name — with one rule about which end of
 * a move is linked: the source, because the destination does not exist yet and a
 * link to a file that is not there opens nothing.
 */
export function buildPlanMarkdown(plan: WritePlan, heading: PlanHeading): string {
  const out: string[] = [`# ${heading.title}`, '', summarize(plan.changes), ''];

  if (plan.changes.length) {
    out.push('| | file |', '| --- | --- |');
    for (const c of plan.changes) out.push(`| ${c.op} | ${cell(c)} |`);
    out.push('');
  } else {
    out.push('Nothing to do.', '');
  }

  // A list, so each warning stays its own line: markdown runs consecutive
  // lines together into one paragraph.
  const warnings = (heading.warnings ?? []).map((w) => w.trim()).filter(Boolean);
  if (warnings.length) {
    out.push('## Warnings', '', ...warnings.map((w) => `- ${w}`), '');
  }

  const diffs = plan.changes.filter((c) => c.diff?.trim());
  if (diffs.length) {
    out.push('## What changes', '');
    for (const c of diffs) {
      out.push(`### ${path.basename(c.path)}`, '', '```diff', c.diff!.trimEnd(), '```', '');
    }
  }

  // The footer names where the answer is, because the answer is no longer in
  // front of you demanding one: a document that just sits there has to say that
  // it is waiting, and on what.
  out.push(
    '---',
    '',
    '_Nothing is written until you press **✓ Apply** in this tab’s toolbar. ' +
      '**✕ Discard** — or closing the tab — forgets it._',
    '',
  );
  return out.join('\n');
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

/** `8 files edited · 2 files moved` — the line the status chip also carries. */
export function summarize(changes: PlanChange[]): string {
  if (!changes.length) return '**Nothing to do.**';
  const counts = new Map<string, number>();
  for (const c of changes) counts.set(c.op, (counts.get(c.op) ?? 0) + 1);
  const parts = [...counts.entries()].map(([op, n]) => {
    const label = (LABEL as Partial<Record<string, [string, string]>>)[op];
    return `${n} ${label ? label[n === 1 ? 0 : 1] : op}`;
  });
  return `**${parts.join(' · ')}**`;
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
  return `${plain(summarize(applied))}, where the plan showed ${plain(summarize(shown))}`;
}

/** The table cell for one change: the path(s), monospaced, linked where they exist. */
function cell(c: PlanChange): string {
  if (c.op === 'move' && c.from) return `${link(c.from)} → \`${c.path}\``;
  return link(c.path);
}

/** A path as a monospace link into the file it names. */
function link(file: string): string {
  return `[\`${file}\`](${vscode.Uri.file(file).toString()})`;
}

/** The summary without its markdown emphasis, for plain-text surfaces. */
export function plain(summary: string): string {
  return summary.replace(/\*\*/g, '');
}
