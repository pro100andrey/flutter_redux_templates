// Locating and running the `frx` CLI from the extension.
//
// The tricky part is PATH: a GUI-launched editor does not inherit the login
// shell's PATH — on Linux the desktop session's environment comes from systemd,
// which never reads a shell rc file, and a Dock-launched VSCode on macOS has the
// same hole — so a `frx` installed by `dart install` is often invisible to
// `child_process`. Asking the OS to find it by spawning the bare name therefore
// depends on how the editor happened to be started.
//
// So we do not ask. `discover.ts` looks for the *file*, through the PATH
// directories and the directory `dart install` writes to, and we spawn the
// absolute path it finds — the child's own PATH decides nothing. The
// `dart run` fallback stays, because it is what makes a fresh clone work with no
// install, but it re-compiles the CLI on every call (~7s against ~6ms), so
// landing on it is said out loud rather than left to be discovered.
//
// Resolve and run, and nothing else: what a version means — how the CLI's
// stands to the extension's, whether a newer one exists — is upgrade_check.ts.
import * as fs from 'fs';
import * as os from 'os';
import * as path from 'path';
import * as vscode from 'vscode';

import * as config from './config';
import { findInstalledFrx } from './discover';
import * as proc from './proc';

let _channel: vscode.OutputChannel | undefined;

/** The shared "FRX" output channel; created lazily. */
export function output(): vscode.OutputChannel {
  return (_channel ??= vscode.window.createOutputChannel('FRX'));
}

/** What every invocation has: the executable plus any fixed leading arguments. */
interface Command {
  cmd: string;
  baseArgs: string[];
  label: string;
}

/**
 * How to invoke frx, and which of `resolveFrx`'s three answers this is — the
 * `frx.path` setting, an installed binary, or the `dart run` fallback.
 *
 * The source is recorded rather than read back off `cmd`, which says less
 * than it seems: the fallback's command is `dart` on macOS and Linux and an
 * absolute `dart.exe` or `dart.bat` on Windows, so a check for the bare name
 * would ask the fallback whether it can be upgraded.
 *
 * Only an installed binary has a `version` — its `--version` was read to
 * prove it is frx at all — and the union says so: a source and an optional
 * version stated one fact twice, and every reader checked both.
 */
export type Invocation =
  | (Command & { source: 'installed'; version: string })
  | (Command & { source: 'configured' | 'dart-run' });

/** The outcome of a run. A spawn failure is reported as `code: -1`. */
export interface RunResult {
  code: number;
  stdout: string;
  stderr: string;
}

/**
 * Resolve how to run frx, trying in order:
 *   1. the `frx.path` setting (explicit binary),
 *   2. an installed binary — searched for as a *file*, through the PATH
 *      directories and then the two directories frx is installed into (`dart
 *      install`'s, then the one-line installer's `~/.frx/bin`), and invoked by
 *      its absolute path,
 *   3. `dart run <repo>/tools/bin/frx.dart` (zero-install; works straight from
 *      a fresh clone as long as the Dart SDK is on PATH).
 *
 * @param targetDir folder the command was invoked on
 * @returns null when nothing is runnable
 */
export async function resolveFrx(
  context: vscode.ExtensionContext,
  targetDir: string | undefined,
): Promise<Invocation | null> {
  const configured = config.binPath();
  if (configured) {
    return { cmd: configured, baseArgs: [], label: configured, source: 'configured' };
  }

  const installed = installedFrx();
  if (installed) {
    // Verified even though the file is right there: the `--version` line is what
    // proves it is really frx and not an unrelated tool of the same name.
    const version = await knownVersion(installed);
    if (version) {
      return {
        cmd: installed,
        baseArgs: [],
        label: `frx ${version} (${installed})`,
        source: 'installed',
        version,
      };
    }
  }

  const frxDart = findFrxDart(context, targetDir);
  const dart = frxDart ? await resolveDart() : null;
  if (frxDart && dart) {
    warnAboutDartRun();
    // Pass the script as an absolute path and let the run's cwd be the target
    // folder: Dart resolves the tools/ package config from the script's own
    // location, while frx sees Directory.current = targetDir (so its printed
    // relative paths are relative to targetDir, like the installed binary).
    return {
      cmd: dart,
      baseArgs: ['run', frxDart],
      label: `dart run ${path.relative(path.dirname(frxDart), frxDart)}`,
      source: 'dart-run',
    };
  }

  return null;
}

/** The last binary asked for `--version`, what the file was then, and the answer. */
let _known: { path: string; mtimeMs: number; size: number; version: Promise<string | null> } | null =
  null;

/**
 * The installed binary's version — from `--version` the first time, and from
 * memory while the file on disk is the same one.
 *
 * Every command resolves frx afresh, and the tree and the audit resolve it
 * separately on every refresh, so this spawn ran twice per change for an
 * answer that only changes when the binary does. The binary is what the answer
 * is keyed on: its path, size and modification time, read with one `stat`. A
 * replaced binary — `frx upgrade`, a reinstall — misses on all of them and is
 * asked again, so nothing here needs invalidating by hand.
 *
 * What is kept is the probe, not its answer: the tree, the audit and the
 * upgrade check all resolve at activation in the same tick, and remembering
 * only a settled answer let all three spawn before the first had one. A probe
 * that comes back empty is forgotten — unless a newer one has already taken
 * its place, which a late failure must not evict.
 */
function knownVersion(cmd: string): Promise<string | null> {
  let mtimeMs: number;
  let size: number;
  try {
    ({ mtimeMs, size } = fs.statSync(cmd));
  } catch {
    return frxVersion(cmd); // let the spawn say what is wrong with it
  }
  if (_known && _known.path === cmd && _known.mtimeMs === mtimeMs && _known.size === size) {
    return _known.version;
  }
  const entry = { path: cmd, mtimeMs, size, version: frxVersion(cmd) };
  _known = entry;
  return entry.version.then((version) => {
    if (!version && _known === entry) _known = null;
    return version;
  });
}

/**
 * Run `<cmd> --version` and return the version string if it prints our
 * `frx <version>` line and exits 0; otherwise null. This both proves the binary
 * exists and confirms it is really frx (guards against an unrelated tool that
 * happens to be named `frx` on PATH).
 */
async function frxVersion(cmd: string): Promise<string | null> {
  const { code, stdout } = await proc.capture(cmd, ['--version'], { timeoutMs: 5000 });
  const m = stdout.trim().match(/^frx\s+(\S+)/);
  return code === 0 && m ? m[1] : null;
}

/** Binds the pure search in `discover.ts` to this machine. */
function installedFrx(): string | undefined {
  return findInstalledFrx({
    platform: process.platform,
    pathVar: process.env.PATH,
    homedir: os.homedir(),
    localAppData: process.env.LOCALAPPDATA,
    isFile: (candidate) => {
      try {
        return fs.statSync(candidate).isFile();
      } catch {
        return false; // Missing, or not readable — either way, not it.
      }
    },
  });
}

/** Whether the `dart run` cost has already been said this session. */
let _warnedAboutDartRun = false;

/**
 * Say what the fallback costs, once.
 *
 * Not a popup: the fallback is legitimate on a fresh clone, and interrupting
 * someone for a working setup is worse than the seconds. But it is three orders
 * of magnitude slower than the binary, and a silent choice that expensive is how
 * it went unnoticed.
 */
function warnAboutDartRun(): void {
  if (_warnedAboutDartRun) return;
  _warnedAboutDartRun = true;
  output().appendLine(
    'FRX: no installed `frx` found — falling back to `dart run`, which ' +
      're-compiles the CLI on every call (seconds, against milliseconds for the ' +
      'binary). Install the binary — on macOS/Linux `curl -fsSL ' +
      'https://raw.githubusercontent.com/pro100andrey/flutter_redux_templates/main/tools/scripts/install.sh | sh`, ' +
      'on Windows the same for install.ps1 piped to `iex`, or `dart install .` in ' +
      'tools/ from a checkout — or set `frx.path`.',
  );
}

/** The probe that found a `dart` that spawns, once it has. */
let _dart: Promise<string | null> | null = null;

/**
 * The command that runs `dart` here — see `proc.findDart` for what that is on
 * Windows — or null when nothing does (a Dock-launched VSCode may lack it).
 *
 * Shown to spawn, and asked once per session once the answer is yes. A yes
 * stays true (the SDK does not vanish under a window), and every resolve on the
 * zero-install path asked again: three at activation in one tick, two per
 * change after. A no is not kept: the user may be installing it right now, and
 * the next command should find it.
 */
export function resolveDart(): Promise<string | null> {
  if (_dart) return _dart;
  const cmd = proc.findDart(proc.hostEnv());
  const probe = cmd
    ? canSpawn(cmd, ['--version']).then((ok) => (ok ? cmd : null))
    : Promise.resolve(null);
  _dart = probe;
  return probe.then((found) => {
    if (!found && _dart === probe) _dart = null;
    return found;
  });
}

/** True if `cmd` can be spawned at all (i.e. it exists), regardless of exit code. */
async function canSpawn(cmd: string, args: string[]): Promise<boolean> {
  // A slow probe is stopped and still means "exists": it spawned.
  const { failed } = await proc.capture(cmd, args, { timeoutMs: 4000 });
  return failed === undefined;
}

/**
 * Find `tools/bin/frx.dart` for the `dart run` fallback. Checks the extension's
 * own parent (dev host: the extension lives at tools/vscode), then walks up from
 * the target folder and every workspace folder looking for `tools/bin/frx.dart`.
 * @returns absolute path to frx.dart, or null
 */
function findFrxDart(
  context: vscode.ExtensionContext,
  targetDir: string | undefined,
): string | null {
  const candidates = [path.join(path.dirname(context.extensionPath), 'bin', 'frx.dart')];

  const starts = [targetDir, ...(vscode.workspace.workspaceFolders ?? []).map((f) => f.uri.fsPath)].filter(
    (s): s is string => Boolean(s),
  );
  for (const start of starts) {
    let dir = start;
    while (true) {
      candidates.push(path.join(dir, 'tools', 'bin', 'frx.dart'));
      const parent = path.dirname(dir);
      if (parent === dir) break;
      dir = parent;
    }
  }

  return candidates.find((c) => fs.existsSync(c)) ?? null;
}

/** How a run's stdout reaches the FRX channel. */
export interface RunOptions {
  /**
   * Log the size of stdout rather than stdout itself.
   *
   * For a read whose stdout is for a parser: the graph behind the tree is a
   * hundred kilobytes of JSON, read on every change, and the channel is where
   * a person looks to see what frx said — not to scroll past the picture's
   * serialised form to find it. Asked for by the caller, never inferred from
   * the arguments. A writing command's `--json` stdout is its changeset alone
   * — in machine mode the CLI sends build_runner's log to stderr, the one
   * place a failed build is explained — so the scaffolders ask for it too and
   * write what changed to the channel themselves. Stderr is always shown
   * whole.
   */
  quiet?: boolean;
  /**
   * Stops the run when aborted: the child is killed and the run resolves
   * `{ code: -1 }` at once, rather than when the child gets round to exiting.
   * What a project session hands its reads, so closing it leaves nothing of
   * its own running.
   */
  signal?: AbortSignal;
  /**
   * Stops the run, as [signal] does, once it has taken this long.
   *
   * None by default, and none on a write: `-b` runs build_runner inside the
   * command, which takes as long as the build does. The reads pass one — see
   * `queries.READ_TIMEOUT_MS` — because a read that never ends holds the
   * refresh queued behind it for good.
   */
  timeoutMs?: number;
}

/**
 * Run `inv` with `args` in `cwd`, streaming output to the FRX channel and also
 * capturing it. Never rejects — a spawn error, a timeout and an abort all come
 * back as `{ code: -1 }`, with the reason on `stderr`.
 */
export async function run(
  inv: Invocation,
  args: string[],
  cwd: string,
  { quiet = false, signal, timeoutMs }: RunOptions = {},
): Promise<RunResult> {
  const out = output();
  const full = [...inv.baseArgs, ...args];
  out.appendLine(`$ ${inv.cmd} ${full.join(' ')}   (cwd: ${cwd})`);
  if (signal?.aborted) {
    out.appendLine('→ not started: cancelled');
    return { code: -1, stdout: '', stderr: 'cancelled' };
  }
  const { code, stdout, stderr, failed, stopped } = await proc.capture(inv.cmd, full, {
    cwd,
    signal,
    timeoutMs,
    onStdout: quiet ? undefined : (d) => out.append(d),
    onStderr: (d) => out.append(d),
  });
  if (stopped) {
    out.appendLine(`→ stopped: ${stopped}`);
    return { code, stdout, stderr: stderr ? `${stderr}\n${stopped}` : stopped };
  }
  if (failed) {
    out.appendLine(failed);
    return { code, stdout, stderr: stderr || failed };
  }
  if (quiet) out.appendLine(`→ exit ${code}, ${stdout.length} chars of stdout`);
  return { code, stdout, stderr };
}

/** Wrap `run` in a progress notification. Not cancellable: the CLI's writes are atomic, and a run interrupted halfway would still finish. */
export function runWithProgress(
  title: string,
  inv: Invocation,
  args: string[],
  cwd: string,
  options: RunOptions = {},
): Thenable<RunResult> {
  return vscode.window.withProgress(
    { location: vscode.ProgressLocation.Notification, title, cancellable: false },
    () => run(inv, args, cwd, options),
  );
}
