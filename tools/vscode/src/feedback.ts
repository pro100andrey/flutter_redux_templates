// What the user is shown once something has run: a failure and its reason, a
// message that leads to the FRX output, a file opened where it matters.
import * as vscode from 'vscode';

import * as frx from './frx';
import type { RunResult } from './frx';
import type { GraphNode } from './queries';

/** A warning that offers to open the FRX output. Not awaited: it stays up until answered. */
export function warnWithOutput(message: string): void {
  void vscode.window.showWarningMessage(message, 'Show output').then((pick) => {
    if (pick) frx.output().show(true);
  });
}

/**
 * Open a file frx created.
 *
 * Unconditional: if you scaffolded it, you are about to edit it. The setting
 * that used to gate this described a fork nobody took.
 */
export async function open(file: string | null | undefined): Promise<void> {
  if (!file) return;
  try {
    const doc = await vscode.workspace.openTextDocument(file);
    await vscode.window.showTextDocument(doc, { preview: false });
  } catch {
    /* non-fatal */
  }
}

/** Report a failed run, surfacing the output channel. */
export function fail(res: RunResult): void {
  frx.output().show(true);
  const detail = reasonLines(res).slice(-3).join(' ');
  vscode.window.showErrorMessage(`FRX failed (exit ${res.code}). ${detail}`.trim());
}

/**
 * The lines of a failed run's output that say why, last the most telling.
 *
 * Not simply the last lines. A usage error prints its reason, a blank line,
 * and then the usage block `package:args` appends — `Usage: frx rename …`,
 * the options, and `Run "frx help" to see global options.` — so the last line,
 * which is all a message has room for, was that footer: a rename refused as
 * ambiguous said only to run `frx help`. So when there is a usage block the
 * reason is the paragraph before it, and a footer on its own is dropped too.
 */
export function reasonLines(res: RunResult): string[] {
  const lines = (res.stderr || res.stdout || '').split('\n').map((l) => l.trim());
  let said = lines;
  const usage = lines.findIndex((l) => l.startsWith('Usage: '));
  if (usage >= 0) {
    const start = lines.findIndex((l) => l !== '');
    const end = lines.indexOf('', start);
    said = lines.slice(start, end >= 0 && end < usage ? end : usage);
  }
  return said.filter((l) => l !== '' && !/^Run ".+ help" to see/.test(l));
}

/**
 * `vscode.open` options that put the cursor on the declaration, or undefined
 * when the node names no position (the file *is* the artifact — an action, a
 * page connector — and its top is the right landing).
 *
 * frx counts lines and columns from 1, the way an editor shows them; the API
 * counts from 0.
 */
export function selectionAt(
  n: Pick<GraphNode, 'line' | 'column'>,
): vscode.TextDocumentShowOptions | undefined {
  if (!n.line) return undefined;
  const at = new vscode.Position(n.line - 1, Math.max(0, (n.column ?? 1) - 1));
  return { selection: new vscode.Range(at, at) };
}
