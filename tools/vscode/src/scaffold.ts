// The shared scaffolding engine. Every "create & wire" command (substate, page,
// action, tabs, the single-file scaffolders) repeats the same pipeline — decide
// the build, run frx, offer an overwrite retry on a collision, surface failures,
// refresh — and this module owns it, so each command is just "gather args → run
// → open what was written".
//
// **Creation shows no plan.** The risk grading is a rule: destructive operations
// always show one, creative ones never do. Creation is the most frequent
// operation and a step added there is paid every time, while the thing a plan
// guards against is undone by one `frx remove`. Rename and removal keep theirs,
// unconditionally — see commands/artifact.ts.
//
// **The CLI builds; the editor only asks it to.** Every writing command runs
// with `--json`, so what it wrote comes back as the changeset — absolute paths,
// the file to open read off it — and with `-b` where the CLI takes it, so
// build_runner runs in the package the CLI wrote to, the way the CLI knows to
// run it. Whether to ask is [buildFlag]'s one decision, made before the run.
//
// The extension's mutable state (the watch, the after-change refresh) arrives
// per call on the `app` context rather than being imported, keeping the engine
// decoupled from activation.
import * as path from 'path';
import * as vscode from 'vscode';

import type { App } from './app';
import * as config from './config';
import * as frx from './frx';
import type { Invocation, RunResult } from './frx';
import * as queries from './queries';
import type { WritePlan } from './queries';
import * as ui from './ui';
import { BUILD_COMMANDS, EXIT, OVERWRITE_HINT } from './generated/contract';

export interface ScaffoldOptions {
  /** Whose watch decides the build, and whose refresh follows the write. */
  app: App;
  inv: Invocation;
  /** The command and its arguments; `--json` and `-b` are this module's to add. */
  args: string[];
  cwd: string;
  title: string;
  /**
   * Prompt + progress title for the collision retry. Omitted by commands that
   * cannot collide: `add-nav` only edits files that must already exist, and is
   * idempotent — it reports "already has" and stops.
   */
  overwritePrompt?: string;
  overwriteTitle?: string;
}

/** What a writing command did: the changeset as applied, and how the build went. */
export interface Written {
  plan: WritePlan;
  /**
   * `generated`: build_runner ran and passed. `watch`: a running watch was left
   * to regenerate. `failed`: it ran and failed — after the files were written,
   * which stay. `none`: not asked for, or not a command that builds.
   */
  build: 'generated' | 'watch' | 'failed' | 'none';
}

/**
 * Run frx to create & wire an artifact, with the shared build / overwrite /
 * failure handling. On success refreshes and returns what was written, for the
 * caller's post-step (open a file, say what happened). Returns null when the
 * user declined the overwrite or nothing was written (a message was already
 * shown).
 */
export async function runScaffold(opts: ScaffoldOptions): Promise<Written | null> {
  const { app, inv, args, cwd } = opts;
  const machine = [...args, '--json', ...(await buildFlag(app, args[0]))];
  // Quiet: stdout is the changeset, which is read rather than shown; what it
  // says is written to the channel below in the shape a person reads.
  // build_runner's own log comes on stderr in machine mode, and that is shown.
  let res = await frx.runWithProgress(opts.title, inv, machine, cwd, { quiet: true });
  if (isCollision(res) && opts.overwritePrompt !== undefined) {
    if (!(await ui.confirmOverwrite(opts.overwritePrompt))) return null;
    res = await frx.runWithProgress(opts.overwriteTitle ?? opts.title, inv, [...machine, '--force'], cwd, {
      quiet: true,
    });
  }

  const plan = queries.parseWritePlan(res.stdout);
  // A failed build exits non-zero after the changeset was applied, and the
  // applied changeset is still printed: that is a write, with a build to report.
  if (!plan?.applied) {
    if (res.code !== 0) {
      ui.fail(res);
    } else {
      frx.output().show(true);
      vscode.window.showWarningMessage(
        'FRX: frx ran, but its report of what it wrote could not be read — see the FRX output.',
      );
    }
    return null;
  }

  app.refresh();
  const out = frx.output();
  for (const c of plan.changes) out.appendLine(`  ${c.op}  ${path.relative(cwd, c.path)}`);
  return { plan, build: buildOutcome(plan, res, app) };
}

/**
 * `-b` for [command], or nothing — the one decision about build_runner, made
 * before the command runs.
 *
 * Never for a command that cannot take it (`BUILD_COMMANDS`, off the CLI's own
 * parsers), never while the watch is running — it regenerates on its own — and
 * otherwise as `frx.runBuildRunner` says. In `ask` mode that means asking now,
 * before anything is written, so the answer rides on the one run: the
 * scaffolders used to ask afterwards and run a build of their own, `add-field`
 * built without asking, and `rename` took `ask` to mean never.
 */
export async function buildFlag(app: App, command: string): Promise<string[]> {
  if (!(BUILD_COMMANDS as readonly string[]).includes(command)) return [];
  if (app.watch?.running) return [];
  switch (config.runBuildRunner()) {
    case 'never':
      return [];
    case 'always':
      return ['-b'];
    case 'ask': {
      const pick = await vscode.window.showInformationMessage(
        `FRX: run build_runner after ${command}?`,
        'Run build_runner',
        'Skip',
      );
      return pick === 'Run build_runner' ? ['-b'] : [];
    }
  }
}

/** What became of the build, from the changeset's own account of it. */
function buildOutcome(plan: WritePlan, res: RunResult, app: App): Written['build'] {
  // The CLI finds a watch by scanning processes; the editor also knows its own.
  if (plan.build?.handedToWatch || (!plan.build?.ran && app.watch?.running)) return 'watch';
  if (!plan.build?.ran) return 'none';
  return res.code === 0 ? 'generated' : 'failed';
}

/**
 * Say what was done — `did` is the sentence, `created substate "profile"` —
 * and what became of the code it needs generated.
 */
export function sayDone(did: string, written: Written): void {
  switch (written.build) {
    case 'generated':
      vscode.window.showInformationMessage(`FRX: ${did} — code generated.`);
      return;
    case 'watch':
      vscode.window.showInformationMessage(`FRX: ${did}. Watch will regenerate the code.`);
      return;
    case 'none':
      vscode.window.showInformationMessage(`FRX: ${did}.`);
      return;
    case 'failed':
      void vscode.window
        .showWarningMessage(`FRX: ${did}, but build_runner failed — see the FRX output.`, 'Show output')
        .then((pick) => {
          if (pick) frx.output().show(true);
        });
  }
}

/**
 * Whether a run was refused because what it would write already exists — the
 * one refusal `--force` answers.
 *
 * **Not the exit code alone.** 70 is every refusal: "Create it with `frx
 * add-package models`", "Substate … not found", a changeset rolled back. Keyed
 * on the code, each of those was offered as "already exists. Overwrite?", and
 * answering yes re-ran the same refusal with `--force` before its real reason
 * surfaced — or never did, on a No. The CLI says [OVERWRITE_HINT] only where
 * `--force` is the remedy, and the sentence is generated from its source, so
 * this reads the CLI's own words rather than a copy of them.
 */
export function isCollision(res: RunResult): boolean {
  return res.code === EXIT.failure && res.stderr.includes(OVERWRITE_HINT);
}
