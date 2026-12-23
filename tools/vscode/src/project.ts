// Which project a command acts on, and the frx it acts with — the preamble the
// commands, the audit's own commands, the Map and the Flow view share, so a
// missing project or CLI is explained the same way everywhere, down to the
// Install and Settings buttons. One helper, told which project to resolve when
// the answer is not a command's usual one.
import * as vscode from 'vscode';

import { MARKER_PATH } from './generated/contract';
import * as resolve from './resolve';
import type { Invocation } from './frx';
import * as paths from './paths';
import * as versions from './upgrade_check';

/**
 * Where "Install frx" sends someone who has the extension and no CLI.
 *
 * The repository's install section rather than the latest release page: it
 * carries the one-line installer for all three platforms, and it keeps working
 * when the release the user would have landed on is superseded.
 */
const INSTALL_DOCS_URL =
  'https://github.com/pro100andrey/flutter_redux_templates#install-the-frx-cli';

/** A project to act on, and the frx to act on it with. */
export interface Target {
  inv: Invocation;
  targetDir: string;
}

/**
 * The project a command acts on, or null when the workspace holds none.
 *
 * In order: the one the command was invoked on (a clicked folder or file); the
 * one the active editor's file belongs to; and otherwise the window's project —
 * the one the tree, the audit and the watch are about (`findWorkspaceRoot`).
 *
 * **Never "the first workspace folder".** That was the fallback, and it is the
 * one folder nothing else in the extension reads: with the folders `[other,
 * mono]` every command failed "no frx project here" beside a tree that was
 * showing `mono`, and with two projects open every command answered "right-click
 * inside the one you mean" — a context menu the extension does not contribute.
 * The active editor comes first because a command run while editing a file of
 * one project is about that project; with no editor, a command acts on what the
 * tree is showing, so the two cannot disagree about which app is "here".
 */
export function commandProject(uri: vscode.Uri | undefined): string | null {
  if (uri) return paths.projectRootFor(uri.fsPath);
  const editing = vscode.window.activeTextEditor?.document.uri;
  if (editing?.scheme === 'file') {
    const own = paths.projectRootFor(editing.fsPath);
    if (own) return own;
  }
  return paths.findWorkspaceRoot();
}

/**
 * The preamble: resolve the project, then frx, explaining a failure of either.
 * Returns `{ inv, targetDir }` ready to run, or null when there is no project
 * or frx is unavailable (a message was already shown).
 *
 * `targetDir` is the project root, not a folder the command was invoked on.
 * The CLI's `--root` only walks *up*, so a directory above the project — a
 * repository where the template was unpacked into a subdirectory — failed every
 * command with "not inside a frx project".
 *
 * @param root the project to act on — by default the one a command is about
 *   (see [commandProject]). What is drawn or audited for the window passes the
 *   session's instead: the Map, the Flow view, and the audit's own commands,
 *   which with two projects open would otherwise repair the one being edited
 *   and re-audit the other.
 */
export async function resolveTarget(
  context: vscode.ExtensionContext,
  root: string | null = commandProject(undefined),
): Promise<Target | null> {
  if (!root) {
    vscode.window.showErrorMessage(
      vscode.workspace.workspaceFolders?.length
        ? `FRX: no frx project here (looked for ${MARKER_PATH}).`
        : 'FRX: open a folder with a frx project first.',
    );
    return null;
  }
  const inv = await resolveOrExplain(context, root);
  return inv ? { inv, targetDir: root } : null;
}

/** Resolve frx, or show an actionable error and return null. */
export async function resolveOrExplain(
  context: vscode.ExtensionContext,
  targetDir: string,
): Promise<Invocation | null> {
  const inv = await resolve.resolveFrx(context, targetDir);
  if (inv) {
    // Said, not awaited: a mismatch is worth a warning, never a wait.
    void versions.noteCompatibility(context, inv);
    return inv;
  }
  // The install instruction leads with the download, not `dart install .`:
  // someone who got here from the Marketplace has the extension and no checkout,
  // and being told to run a command inside a directory they do not have is a
  // dead end. Contributors already know the other way.
  //
  // Said, not awaited. A notification that offers buttons stays up until it is
  // answered, and the promise behind it stays pending for as long as it does;
  // the answer here is null either way, so there is nothing to wait for.
  // Awaiting it held every command's promise open until a click — invisible in
  // the editor, and how `frx.doctor` ran out the integration test's 60s on a
  // runner with neither a binary nor a dart to `dart run` with.
  void vscode.window
    .showErrorMessage(
      'FRX: could not find the `frx` CLI. Install it, set `frx.path`, or open the ' +
        'monorepo so its tools/ package is reachable.',
      'Install frx',
      'Open Settings',
    )
    .then((pick) => {
      if (pick === 'Install frx') {
        vscode.env.openExternal(vscode.Uri.parse(INSTALL_DOCS_URL));
      } else if (pick === 'Open Settings') {
        vscode.commands.executeCommand('workbench.action.openSettings', 'frx.path');
      }
    });
  return null;
}
