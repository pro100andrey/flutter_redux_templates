// The Health section of the FRX panel: what is wrong with the project and what
// is running for it — the audit, the generated code, the `build_runner` watch,
// and whether a change generates code by itself.
//
// It reads nothing of its own. The audit is the doctor's and the watch the
// session's; this says in one place, in words and with the button beside them,
// what two status-bar chips said as icons. The count of problems is on the
// panel's own icon, so it is seen with the panel shut.
import * as path from 'path';
import * as vscode from 'vscode';

import type { BuildRunnerMode } from './config';
import type { FrxDoctor } from './doctor';
import { selectionAt } from './feedback';
import type { DoctorFinding } from './queries';
import type { FrxWatch } from './watch';

/** A Health row, with the findings under it when it stands for several. */
export class HealthItem extends vscode.TreeItem {
  findings?: readonly DoctorFinding[];
}

/**
 * When build_runner is run, as its row says it. One word, like every row here:
 * in a panel as narrow as VS Code opens it there is room for a dozen letters
 * after the name, and the rest of a longer answer was cut.
 */
const RUNS: Record<BuildRunnerMode, string> = {
  always: 'always',
  never: 'never',
  ask: 'asks',
};

export class FrxHealth implements vscode.TreeDataProvider<HealthItem>, vscode.Disposable {
  private readonly _emitter = new vscode.EventEmitter<undefined>();
  readonly onDidChangeTreeData = this._emitter.event;
  private readonly _subs: vscode.Disposable[];

  /** @param _mode whether a change generates code, for the session's project */
  constructor(
    private readonly _doctor: Pick<FrxDoctor, 'audit' | 'onDidChange'>,
    private readonly _watch: Pick<FrxWatch, 'enabled' | 'running' | 'onDidChange'>,
    private readonly _mode: () => BuildRunnerMode,
  ) {
    this._subs = [_doctor.onDidChange(() => this.redraw()), _watch.onDidChange(() => this.redraw())];
  }

  redraw(): void {
    this._emitter.fire(undefined);
  }

  /** The panel icon's count: every finding of the last audit, or none to show. */
  get badge(): vscode.ViewBadge | undefined {
    const audit = this._doctor.audit;
    if ('pending' in audit || audit.findings.length === 0) return undefined;
    const value = audit.findings.length;
    return { value, tooltip: `frx doctor: ${value} problem${value === 1 ? '' : 's'}` };
  }

  getTreeItem(item: HealthItem): vscode.TreeItem {
    return item;
  }

  getChildren(item?: HealthItem): HealthItem[] {
    if (item) return (item.findings ?? []).map(finding);
    const audit = this._doctor.audit;
    const rows =
      'pending' in audit
        ? [row('Wiring', 'question', audit.pending)]
        : [
            audited('Wiring', audit.findings.filter((f) => f.fix !== 'build_runner')),
            audited('Codegen', audit.findings.filter((f) => f.fix === 'build_runner')),
          ];
    return [...rows, this._watchRow(), this._modeRow()];
  }

  private _watchRow(): HealthItem {
    const { running, enabled } = this._watch;
    const item = running
      ? row('Watch', 'sync~spin', 'on')
      : enabled
        ? row('Watch', 'warning', 'stopped', 'list.warningForeground')
        : row('Watch', 'sync-ignored', 'off');
    item.contextValue = running ? 'frxWatchOn' : 'frxWatchOff';
    item.tooltip =
      (running ? 'Generating code on save' : enabled ? 'Stopped by itself' : 'Off') +
      ': dart run build_runner watch --workspace. Click for its output.';
    item.command = { command: 'frx.showWatchOutput', title: 'Show watch output' };
    return item;
  }

  private _modeRow(): HealthItem {
    // The watch regenerates on save, so the answer waits until it is off.
    const item = row('build_runner', 'gear', this._watch.running ? 'by watch' : RUNS[this._mode()]);
    item.tooltip = 'build_runner: whether a change that needs generated code also generates it. Click to change.';
    item.command = { command: 'frx.codegen', title: 'Generate code after a change…' };
    return item;
  }

  dispose(): void {
    for (const s of this._subs) s.dispose();
    this._emitter.dispose();
  }
}

function row(label: string, icon: string, description: string, color?: string): HealthItem {
  const item = new HealthItem(label, vscode.TreeItemCollapsibleState.None);
  item.description = description;
  item.tooltip = `${label}: ${description}`;
  // Else a screen reader reads the tooltip, and not what the row says.
  item.accessibilityInformation = { label: `${label}, ${description}` };
  item.iconPath = new vscode.ThemeIcon(icon, color ? new vscode.ThemeColor(color) : undefined);
  return item;
}

/** One side of the audit: ok when it found nothing, else how many, and them under it. */
function audited(label: string, findings: readonly DoctorFinding[]): HealthItem {
  if (findings.length === 0) return row(label, 'pass', 'ok', 'testing.iconPassed');
  const failed = findings.some((f) => f.severity === 'error');
  const item = row(
    label,
    failed ? 'error' : 'warning',
    `${findings.length} problem${findings.length === 1 ? '' : 's'}`,
    failed ? 'list.errorForeground' : 'list.warningForeground',
  );
  item.collapsibleState = vscode.TreeItemCollapsibleState.Expanded;
  // Another row to the editor than the one that said all is well, which it
  // would otherwise keep shut: problems are open when they arrive.
  item.id = `${label}: problems`;
  item.findings = findings;
  // The wand: `doctor --fix` takes everything it can, so it stands on the
  // row that says how much there is rather than on one finding.
  if (findings.some((f) => f.fix)) item.contextValue = 'frxFixable';
  return item;
}

/**
 * One finding: its file's name, then what is wrong with it. The CLI's line starts
 * with the whole path, and in a panel's width that was all of it there was room for.
 */
function finding(f: DoctorFinding): HealthItem {
  const [where, ...what] = f.message.split(' ');
  const named = f.file?.endsWith(where) && what.length > 0;
  const item = new HealthItem(
    named ? path.basename(where) : f.message,
    vscode.TreeItemCollapsibleState.None,
  );
  if (named) item.description = what.join(' ').replace(/^[—→:] ?/, '');
  item.tooltip = f.message;
  if (f.file) {
    item.command = {
      command: 'vscode.open',
      title: 'Open',
      arguments: [vscode.Uri.file(f.file), selectionAt(f)],
    };
  }
  return item;
}
