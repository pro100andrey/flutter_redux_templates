// Whether a command that changes generated code also generates it: asked once
// for a project, kept, and changed from the panel's Health section.
//
// `frx.runBuildRunner` says `always` or `never` for every project of whoever set
// it. Left at `ask`, the answer is this project's own and lives in
// `workspaceState` beside the watch toggle — not in `.vscode/settings.json`,
// which is the repository's file and not the place for one person's preference.
import * as vscode from 'vscode';

import * as config from './config';
import type { BuildRunnerMode } from './config';

const keyOf = (root: string): string => `frx.build:${root}`;

const changed = new vscode.EventEmitter<void>();
/** Fired when a project's answer is given, changed or forgotten. */
export const onDidChange = changed.event;

/** What to do for [root]: the setting when it decides, else the project's own answer, else `ask`. */
export function codegenMode(context: vscode.ExtensionContext, root: string): BuildRunnerMode {
  const set = config.runBuildRunner();
  return set === 'ask' ? context.workspaceState.get<BuildRunnerMode>(keyOf(root), 'ask') : set;
}

async function keep(context: vscode.ExtensionContext, root: string, mode: BuildRunnerMode): Promise<void> {
  await context.workspaceState.update(keyOf(root), mode === 'ask' ? undefined : mode);
  changed.fire();
}

/**
 * The question a project is asked at its first change that needs code
 * generated. Whether to generate now; undefined when it was cancelled, and with
 * it the command.
 *
 * Modal: the command waits on the answer, and a notification can be hidden — Do
 * Not Disturb, or just a busy corner — which left the command doing nothing,
 * with no progress shown, until someone found the bell.
 */
export async function askCodegen(context: vscode.ExtensionContext, root: string): Promise<boolean | undefined> {
  const pick = await vscode.window.showInformationMessage(
    'FRX: generate code after every change that needs it?',
    {
      modal: true,
      detail:
        'build_runner makes the freezed and route code a change like this one needs. ' +
        'Always and Never are kept for this project; change the answer in the FRX panel, under Health.',
    },
    'Always',
    'Never',
    'Just This Once',
  );
  if (pick === undefined) return undefined;
  if (pick !== 'Just This Once') await keep(context, root, pick === 'Always' ? 'always' : 'never');
  return pick !== 'Never';
}

/** Change [root]'s answer — from the Health row, or by name in the palette. */
export async function chooseCodegen(context: vscode.ExtensionContext, root: string): Promise<void> {
  if (config.runBuildRunner() !== 'ask') {
    // The setting decides, so an answer kept here would change nothing.
    await vscode.commands.executeCommand('workbench.action.openSettings', 'frx.runBuildRunner');
    return;
  }
  const now = codegenMode(context, root);
  const rows: (vscode.QuickPickItem & { mode: BuildRunnerMode })[] = [
    { mode: 'always', label: 'Always', detail: 'The command runs build_runner itself and waits for it.' },
    { mode: 'never', label: 'Never', detail: 'Run build_runner yourself, or keep the watch on.' },
    { mode: 'ask', label: 'Ask', detail: 'At the next change that needs it.' },
  ];
  const pick = await vscode.window.showQuickPick(
    rows.map((r) => (r.mode === now ? { ...r, description: 'now' } : r)),
    { title: 'FRX — Generate code after a change', placeHolder: 'Kept for this project' },
  );
  if (pick) await keep(context, root, pick.mode);
}
