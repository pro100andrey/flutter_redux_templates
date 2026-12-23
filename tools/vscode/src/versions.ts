// Versions: this extension's own, how the resolved CLI's stands to it, and the
// upgrade when the two have parted. `frx.ts` finds the CLI and runs it; what
// its version means is this module's business.
import * as os from 'os';
import * as vscode from 'vscode';

import * as frx from './frx';
import type { Invocation } from './frx';

/** How the CLI's version stands to the extension's, by major.minor. */
export type Compatibility = 'same' | 'cli-older' | 'cli-newer';

/**
 * Whether a CLI at [cliVersion] and an extension at [extVersion] are the pair
 * that shipped together.
 *
 * Major.minor only. The two are released on one tag, so they agree exactly
 * when installed together; what this catches is the other case — a Marketplace
 * update landing on a machine whose binary was never re-installed, or the
 * reverse — and there the patch digit is noise: the editor reads the CLI's
 * contract out of generated constants, and that contract moves with the minor.
 * A version neither side can parse is `same`, because a mismatch that cannot be
 * shown should not be claimed.
 */
export function compatibility(cliVersion: string, extVersion: string): Compatibility {
  const cli = majorMinor(cliVersion);
  const ext = majorMinor(extVersion);
  if (!cli || !ext) return 'same';
  if (cli[0] === ext[0] && cli[1] === ext[1]) return 'same';
  return cli[0] < ext[0] || (cli[0] === ext[0] && cli[1] < ext[1]) ? 'cli-older' : 'cli-newer';
}

function majorMinor(version: string): [number, number] | null {
  const m = /^v?(\d+)\.(\d+)/.exec(version.trim());
  return m ? [Number(m[1]), Number(m[2])] : null;
}

/** Whether the pair has been compared this session. */
let _compatNoted = false;

/**
 * Warn, once per session, when the resolved CLI and this extension are not the
 * pair that shipped together.
 *
 * The failure it names is quiet: an extension a minor ahead offers a `--kind`
 * the binary rejects, and the user sees "FRX failed (exit 64)" with no hint
 * that the two halves have parted. A CLI that is behind can be brought up from
 * here, since `frx upgrade` is the CLI's own; an extension that is behind is
 * the Marketplace's to update, so that direction only says so.
 *
 * Only an installed binary has a version to compare — it was read off its
 * `--version` to prove it is frx at all. Asked by whoever resolved it: the
 * session as it opens, and each command.
 */
export async function noteCompatibility(
  context: vscode.ExtensionContext,
  inv: Invocation,
): Promise<void> {
  if (inv.source !== 'installed' || _compatNoted) return;
  const cliVersion = inv.version;
  _compatNoted = true;
  const ext = extensionVersion(context);
  if (!ext) return;
  const how = compatibility(cliVersion, ext);
  if (how === 'same') return;
  if (how === 'cli-older') {
    const pick = await vscode.window.showWarningMessage(
      `FRX: the frx CLI is ${cliVersion} and this extension is ${ext}. They ship ` +
        'together; the editor may offer options this binary does not have.',
      'Upgrade frx',
    );
    if (pick === 'Upgrade frx') {
      await upgradeFrx(inv);
      // The binary changed under us: compare again on the next resolve rather
      // than staying quiet about a pair that may still not match.
      _compatNoted = false;
    }
    return;
  }
  vscode.window.showWarningMessage(
    `FRX: the frx CLI is ${cliVersion}, newer than this extension (${ext}). ` +
      'Update the FRX extension from the Marketplace to match it.',
  );
}

/**
 * This extension's own version, as the manifest states it — read off the
 * running extension, never a constant in source, which would be a fourth
 * statement of a fact three files already have to agree on.
 */
export function extensionVersion(context: vscode.ExtensionContext): string | null {
  const own = context.extension?.packageJSON?.version;
  return typeof own === 'string' ? own : null;
}

/**
 * Run `frx upgrade` on the resolved binary, with progress, and say how it went.
 *
 * `resolveFrx` re-resolves on every command, and what it remembers of the
 * binary is keyed on the file itself (see `knownVersion` in resolve.ts) — so
 * the replaced binary is what the next command spawns, with nothing here to
 * invalidate.
 */
async function upgradeFrx(inv: Invocation): Promise<void> {
  const res = await frx.runWithProgress('FRX: frx upgrade…', inv, ['upgrade'], os.homedir());
  const last = (res.stdout.trim().split('\n').pop() ?? '').trim();
  if (res.code === 0) {
    vscode.window.showInformationMessage(`FRX: ${last || 'frx upgraded.'}`);
  } else {
    frx.output().show(true);
    vscode.window.showErrorMessage(`FRX: frx upgrade failed (exit ${res.code}) — see the FRX output.`);
  }
}
