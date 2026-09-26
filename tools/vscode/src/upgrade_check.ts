// Versions: this extension's own, how the resolved CLI's stands to it, and
// whether a newer CLI exists — and the upgrade, when one is wanted. `frx.ts`
// finds the CLI and runs it; what its version means is this module's business.
//
// **Once a day, ask the installed `frx` whether a newer release exists.** The
// CLI already answers this: `frx upgrade --check --json` reports
// `{status: "available" | "current", from, to}` and exits 1 when there is
// something to install, a contract written so a command could be gated on it.
// The editor is the one surface a user has open every day and never types
// `frx upgrade --check` into, so this is where the answer was going unheard.
//
// Quiet by construction. The `dart run` fallback is never asked — it has
// nothing installed to upgrade — at most once per interval, and nothing here
// ever surfaces a failure: a machine that is offline, a release endpoint that
// is down and a binary too old to know `--check` all look the same from here,
// and none of them is the user's problem to hear about.
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import * as vscode from 'vscode';

import * as frx from './frx';
import type { Invocation, RunResult } from './frx';
import { READ_TIMEOUT_MS } from './queries';

/** How often the question is worth asking. */
export const CHECK_INTERVAL_MS = 24 * 60 * 60 * 1000;

/** Where the last check's time is kept, across windows and sessions. */
export const LAST_CHECK_KEY = 'frx.upgradeCheck.lastMs';

/**
 * Whether a check is due, given when the last one ran.
 *
 * Never checked, or checked a full interval ago, means due. A last-check time
 * in the future — a clock that was set back — is treated as never: waiting out
 * an interval measured from a time that has not happened yet could mean waiting
 * for days.
 */
export function isDue(
  lastCheckedMs: number | undefined,
  nowMs: number,
  intervalMs: number = CHECK_INTERVAL_MS,
): boolean {
  if (lastCheckedMs === undefined || !Number.isFinite(lastCheckedMs)) return true;
  if (lastCheckedMs > nowMs) return true;
  return nowMs - lastCheckedMs >= intervalMs;
}

/** What `frx upgrade --check --json` prints. */
export interface UpgradeCheck {
  status: string;
  from?: string;
  to?: string;
}

/** The parsed check, or null for anything that is not one. */
export function parseCheck(stdout: string): UpgradeCheck | null {
  try {
    const parsed = JSON.parse(stdout);
    return parsed && typeof parsed.status === 'string' ? (parsed as UpgradeCheck) : null;
  } catch {
    return null;
  }
}

/**
 * Ask, if due, and offer the upgrade when there is one.
 *
 * The time is recorded before the ask rather than after a success, so a
 * failing check is retried tomorrow and not on every window — an offline
 * morning would otherwise mean a spawn per activation until the network came
 * back, for a question whose answer can wait.
 *
 * Keyed on where the invocation came from, not on what its command looks like:
 * the fallback's command is `dart` on macOS and Linux and an absolute
 * `dart.exe` or `dart.bat` on Windows, and a check for the bare name would let
 * the fallback be asked — and offer an "Upgrade" with nothing to replace.
 */
export async function maybeCheckForUpgrade(
  context: vscode.ExtensionContext,
  inv: Invocation,
  nowMs: number = Date.now(),
): Promise<void> {
  try {
    if (inv.source === 'dart-run') return;
    if (!isDue(context.globalState.get<number>(LAST_CHECK_KEY), nowMs)) return;
    await context.globalState.update(LAST_CHECK_KEY, nowMs);

    // Bounded like any read, and more to the point here: this one waits on the
    // network, and nothing about an unreachable release endpoint says it will
    // ever answer.
    const res = await frx.run(inv, ['upgrade', '--check', '--json'], os.homedir(), {
      quiet: true,
      timeoutMs: READ_TIMEOUT_MS,
    });
    const check = parseCheck(res.stdout);
    if (!check || check.status !== 'available') return;

    const pick = await vscode.window.showInformationMessage(
      `FRX: frx ${check.to ?? ''} is available` + (check.from ? ` (installed: ${check.from}).` : '.'),
      'Upgrade',
      'Not now',
    );
    if (pick === 'Upgrade') await upgradeFrx(inv);
  } catch {
    // An upgrade check is never worth an error.
  }
}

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
  const cliVersion = inv.version;
  if (inv.source !== 'installed' || !cliVersion || _compatNoted) return;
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
 * This extension's own version, as the manifest states it.
 *
 * Read off the running extension first, and off the manifest beside it
 * otherwise — never a constant in source, which would be a fourth statement of
 * a fact three files already have to agree on.
 */
export function extensionVersion(context: vscode.ExtensionContext): string | null {
  const own = context.extension?.packageJSON?.version;
  if (typeof own === 'string') return own;
  try {
    const manifest = JSON.parse(fs.readFileSync(path.join(context.extensionPath, 'package.json'), 'utf8'));
    return typeof manifest?.version === 'string' ? manifest.version : null;
  } catch {
    return null;
  }
}

/** The upgrade running now, which a second ask joins. */
let _upgrading: Promise<RunResult> | null = null;

/**
 * Run `frx upgrade` on the resolved binary, with progress, and say how it went.
 *
 * One at a time: the compatibility warning and the daily check can both be
 * on screen offering Upgrade, and two runs replacing one binary at once race
 * — on Windows the second fails "cannot move aside". Asked while one runs,
 * this answers with that one.
 *
 * `resolveFrx` re-resolves on every command, and what it remembers of the
 * binary is keyed on the file itself (see `knownVersion` in frx.ts) — so the
 * replaced binary is what the next command spawns, with nothing here to
 * invalidate.
 */
export function upgradeFrx(inv: Invocation): Promise<RunResult> {
  return (_upgrading ??= runUpgrade(inv).finally(() => (_upgrading = null)));
}

async function runUpgrade(inv: Invocation): Promise<RunResult> {
  const res = await frx.runWithProgress('FRX: frx upgrade…', inv, ['upgrade'], os.homedir());
  const last = (res.stdout.trim().split('\n').pop() ?? '').trim();
  if (res.code === 0) {
    vscode.window.showInformationMessage(`FRX: ${last || 'frx upgraded.'}`);
  } else {
    frx.output().show(true);
    vscode.window.showErrorMessage(`FRX: frx upgrade failed (exit ${res.code}) — see the FRX output.`);
  }
  return res;
}
