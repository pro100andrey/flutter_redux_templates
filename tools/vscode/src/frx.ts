// Running the `frx` CLI from the extension: the shared output channel and one
// run with its output streamed there. Finding what to run is resolve.ts; what a
// version means is upgrade_check.ts.
import * as vscode from 'vscode';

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
