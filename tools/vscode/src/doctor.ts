// The doctor health service: runs `frx doctor --json`, keeps what it said for the
// panel's Health section, and mirrors its findings into a DiagnosticCollection
// (Problems panel + inline squiggles) and an ambient status-bar chip
// (✓ / ⚠ N / ✗ N). A stateful service like FrxWatch — it owns its collection +
// status item and hands them back for subscription.
import * as vscode from 'vscode';

import * as diag from './diagnostics';
import { fail } from './feedback';
import * as frx from './frx';
import * as resolve from './resolve';
import { EXIT } from './generated/contract';
import * as project from './project';
import * as queries from './queries';
import type { DoctorFinding } from './queries';

/** What the last audit came to: its findings, or why there are none to show. */
export type Audit = { findings: readonly DoctorFinding[] } | { pending: string };

export class FrxDoctor {
  private _audit: Audit = { pending: 'never run' };
  private readonly _changed = new vscode.EventEmitter<void>();
  /** Fired when an audit has ended, however it did — [audit] is then its result. */
  readonly onDidChange = this._changed.event;
  private readonly _collection: vscode.DiagnosticCollection;
  private readonly _status: vscode.StatusBarItem;

  /**
   * @param _root the project this audits — the session's, fixed for its life
   *   (see `session.ts`)
   * @param _onChange the full refresh (tree + this) — after a run, a --fix
   * @param _signal the session's: aborted when it closes, which stops an audit
   */
  constructor(
    private readonly _context: vscode.ExtensionContext,
    private readonly _root: string,
    private readonly _onChange: () => unknown,
    private readonly _signal?: AbortSignal,
  ) {
    this._collection = vscode.languages.createDiagnosticCollection('frx');
    this._status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Left, 99);
    this._status.command = 'workbench.actions.view.problems';
    // Shown from the start, before any audit has run. The chip used to appear
    // only at the end of a *successful* refresh, so every way an audit can bail
    // — no workspace root, no frx on PATH, unparseable output — looked
    // identical to the extension not being active at all.
    this._pending('never run');
    this._status.show();
  }

  get audit(): Audit {
    return this._audit;
  }

  /** No audit to show yet, or the last one could not be run. */
  private _pending(why: string): void {
    this._audit = { pending: why };
    this._status.text = '$(question) doctor';
    this._status.backgroundColor = undefined;
    this._status.tooltip = `frx doctor: ${why}. Click to open the Problems panel.`;
    this._changed.fire();
  }

  /** The disposables to register (diagnostic collection + status item). */
  get disposables(): vscode.Disposable[] {
    return [this._collection, this._status, this._changed];
  }

  /**
   * Run `frx doctor --json` and mirror its findings into the collection + status
   * chip. Silent — a resolve/parse failure just leaves the previous set in place.
   * One at a time: the session's scheduler is the only caller, so a slower stale
   * audit cannot overwrite a fresher one.
   */
  async refresh(): Promise<void> {
    const root = this._root;
    const inv = await resolve.resolveFrx(this._context, root);
    if (!inv) {
      this._pending('frx not found — set `frx.path` or install the CLI');
      return;
    }

    const parsed = await queries.doctor(inv, root, this._signal);
    if (!parsed) {
      // e.g. project-not-found (exit 70, no JSON). The previous findings stay
      // in the Problems panel; the chip says they are no longer current.
      this._pending('last audit could not be read — see the FRX output');
      return;
    }

    diag.publishByFile(
      this._collection,
      parsed.findings ?? [],
      (f) => {
      const severity =
        f.severity === 'error' ? vscode.DiagnosticSeverity.Error : vscode.DiagnosticSeverity.Warning;
      // A lightbulb needs a text document to hang off, and a finding with no
      // file has none — it is about a directory, or about a file's absence. So
      // a fixable one that lands on the workspace root names its own remedy in
      // the sentence: the alternative is a Problems entry that says a fix
      // exists and offers no way to reach it, which is the failure this whole
      // fallback was added to end, one level down.
      const how = !f.file && f.fix ? ' — run “FRX: Doctor — fix”.' : '';
      const d = new vscode.Diagnostic(
        // On the declaration the CLI named when it named one; the top of the
        // file otherwise — see `rangeFor`.
        diag.rangeFor(f),
        `frx doctor: ${f.message}${how}`,
        severity,
      );
      d.source = 'frx';
      // Tag auto-fixable findings so the code-action provider can offer a fix.
      if (f.fix) d.code = f.fix;
      return d;
      },
      // Where a finding with no file goes. The workspace root is the honest
      // anchor for one that is about the project rather than about a line.
      root,
    );

    this._renderStatus(parsed.findings ?? []);
  }

  /** Update the status-bar doctor chip from the full findings list. */
  private _renderStatus(findings: DoctorFinding[]): void {
    this._audit = { findings };
    const errors = findings.filter((f) => f.severity === 'error').length;
    const warnings = findings.length - errors;
    // Named in the tooltip because the lightbulb cannot always carry it: a
    // finding about a directory has no document to raise one on, and the chip
    // is the one surface that is always there.
    const fixable = findings.filter((f) => f.fix).length;
    if (errors > 0) {
      this._status.text = `$(error) ${errors}`;
      this._status.backgroundColor = new vscode.ThemeColor('statusBarItem.errorBackground');
    } else if (warnings > 0) {
      this._status.text = `$(warning) ${warnings}`;
      this._status.backgroundColor = undefined;
    } else {
      this._status.text = '$(pass) doctor';
      this._status.backgroundColor = undefined;
    }
    this._status.tooltip =
      findings.length === 0
        ? 'frx doctor: no issues. Click to open the Problems panel.'
        : `frx doctor: ${errors} error(s), ${warnings} warning(s)` +
          (fixable > 0 ? `, ${fixable} auto-fixable (“FRX: Doctor — fix”)` : '') +
          '. Click to open the Problems panel.';
    this._status.show();
    this._changed.fire();
  }

  /**
   * Run `frx doctor` and reveal its findings in the FRX output channel.
   *
   * On this audit's own project, not the active editor's: the findings it
   * re-mirrors are this one's, and with two projects open "Doctor — fix" would
   * otherwise repair the one being edited and then re-audit the other.
   */
  async run(): Promise<void> {
    const res = await this._command('FRX: doctor…', []);
    if (!res) return;
    frx.output().show(true); // findings streamed here; exit 1 just means "issues found"
    if (couldNotAudit(res.code)) fail(res);
    this._onChange(); // mirror the same findings into the Problems panel
  }

  /** Run `frx doctor --fix` (from a Problems-panel quick-fix), then re-audit — see [run] for which project. */
  async fix(): Promise<void> {
    const res = await this._command('FRX: doctor --fix…', ['--fix']);
    if (!res) return;
    if (couldNotAudit(res.code)) {
      fail(res);
      return;
    }
    vscode.window.showInformationMessage('FRX: doctor --fix applied.');
    this._onChange(); // re-audit: cleared findings drop out of the Problems panel
  }

  /** `frx doctor` with [flags], on this audit's project; undefined when it cannot be run. */
  private async _command(title: string, flags: string[]): Promise<frx.RunResult | undefined> {
    const target = await project.resolveTarget(this._context, this._root);
    if (!target) return;
    const { inv, targetDir } = target;
    return frx.runWithProgress(title, inv, ['doctor', ...flags, '--root', targetDir], targetDir);
  }
}

/**
 * Whether a doctor run stopped short of a verdict.
 *
 * It has two: 0 for a clean project and `EXIT.found` for errors found. Every
 * other exit — a refusal, a crash, or -1 for a spawn that failed or was
 * stopped — means it could not audit at all.
 */
function couldNotAudit(code: number): boolean {
  return code !== 0 && code !== EXIT.found;
}
