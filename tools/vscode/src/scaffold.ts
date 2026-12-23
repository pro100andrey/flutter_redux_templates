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
// the file to open read off it — and with `-b` or `--no-build-runner` where
// the CLI takes one, so build_runner runs in the package the CLI wrote to, the
// way the CLI knows to run it, or not at all. Which is [buildFlag]'s one
// decision, made before the run.
//
// The extension's mutable state (the watch, the after-change refresh) arrives
// per call on the `app` context rather than being imported, keeping the engine
// decoupled from activation.
import * as path from 'path';
import * as vscode from 'vscode';

import type { App } from './app';
import * as config from './config';
import { fail, open, warnWithOutput } from './feedback';
import * as frx from './frx';
import type { Invocation, RunResult } from './frx';
import type { Target } from './project';
import * as queries from './queries';
import type { WritePlan } from './queries';
import * as ui from './ui';
import { BUILD_COMMANDS, EXIT, OVERWRITE_HINT } from './generated/contract';

export interface ScaffoldOptions {
  /** Whose watch decides the build, and whose refresh follows the write. */
  app: App;
  inv: Invocation;
  /** The command and its arguments; `--json` and the build flag are this module's to add. */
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

/** A "create & wire" command once its questions are answered — see [create]. */
export interface Creation {
  app: App;
  target: Target;
  /** The command and its arguments; `--root` is [create]'s to add. */
  args: string[];
  title: string;
  /** The collision question, and what the progress says is being overwritten. */
  overwrite?: { prompt: string; subject: string };
  /** The filename suffix of the file to open afterwards. */
  open?: string;
  /** The closing sentence, `created substate "profile"`, when [sayDone] says it. */
  did?: string;
}

/**
 * [runScaffold] on the target's project, then what every creation ends with:
 * the file to edit next, opened, and what was done, said.
 */
export async function create(c: Creation): Promise<Written | null> {
  const { inv, targetDir } = c.target;
  const written = await runScaffold({
    app: c.app,
    inv,
    args: [...c.args, '--root', targetDir],
    cwd: targetDir,
    title: c.title,
    overwritePrompt: c.overwrite?.prompt,
    overwriteTitle: c.overwrite && `FRX: overwriting ${c.overwrite.subject}…`,
  });
  if (!written) return null;
  if (c.open !== undefined) await open(queries.writtenFile(written.plan, c.open));
  if (c.did !== undefined) sayDone(c.did, written);
  return written;
}

/**
 * Run frx to create & wire an artifact, with the shared build / overwrite /
 * failure handling. On success refreshes and returns what was written, for the
 * caller's post-step (open a file, say what happened). Returns null when the
 * user cancelled the build question or declined the overwrite, or nothing was
 * written (a message was already shown).
 */
export async function runScaffold(opts: ScaffoldOptions): Promise<Written | null> {
  const { app, inv, args, cwd } = opts;
  const build = await buildFlag(app, args[0], cwd);
  if (!build) return null;
  const machine = [...args, '--json', ...build];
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
      fail(res);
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
  sayWarnings(plan.warnings);
  return { plan, build: buildOutcome(args[0], plan, res, watchBuilds(app, cwd)) };
}

/**
 * Write what the CLI warned about to the channel, one per line, and return
 * how many there were.
 *
 * In machine mode the CLI's narration is not printed — stdout is the report —
 * so a warning arrives in the report or not at all; read and dropped, it left
 * a toast saying `added field` about a field that was already there, and a
 * channel without the line that said so.
 */
export function logWarnings(warnings: readonly string[] | undefined): number {
  const out = frx.output();
  for (const w of warnings ?? []) out.appendLine(`  ⚠ ${w}`);
  return warnings?.length ?? 0;
}

/** [logWarnings], and a notification that sums them up, beside the closing message. */
function sayWarnings(warnings: readonly string[] | undefined): void {
  const count = logWarnings(warnings);
  if (count === 0) return;
  const summary = count === 1 ? warnings![0] : `${count} warnings — see the FRX output.`;
  warnWithOutput(`FRX: ${summary}`);
}

/** Whether [command] has a build step — takes `-b` (off the CLI's own parsers). */
function builds(command: string): boolean {
  return (BUILD_COMMANDS as readonly string[]).includes(command);
}

/**
 * Whether the editor's own watch is running for [root] — the project the
 * command writes to, which is not always the session's: a file of a second
 * project open in the editor is written to with the first one's watch
 * building nothing of it.
 */
function watchBuilds(app: App, root: string): boolean {
  return !!app.watch?.running && app.watch.root === root;
}

/** The flag that says "do not build", which a `.frxrc` default cannot overrule. */
const NO_BUILD = '--no-build-runner';

/**
 * The build flag for [command] writing into [root] — the one decision about
 * build_runner, made before the command runs. Null when the user cancelled
 * the question, and with it the command.
 *
 * Nothing for a command that cannot take it (`BUILD_COMMANDS`). Otherwise
 * always one flag, `-b` or `--no-build-runner`, and never left to the CLI: a
 * `.frxrc` can default the build on, and a decision not to build — the
 * setting, a Skip, a running watch — would have been overruled by it with the
 * flag merely absent. Not while the project's watch is running, which
 * regenerates on its own; otherwise as `frx.runBuildRunner` says. In `ask`
 * mode that means asking now, before anything is written, so the answer rides
 * on the one run: the same question at the same moment for every command that
 * builds, a scaffold, a field, a rename or a removal.
 *
 * The question is modal. The command waits on it, and a notification can be
 * hidden — Do Not Disturb, or just a busy corner — which left the command
 * doing nothing, with no progress shown, until someone found the bell.
 */
export async function buildFlag(app: App, command: string, root: string): Promise<string[] | null> {
  if (!builds(command)) return [];
  if (watchBuilds(app, root)) return [NO_BUILD];
  switch (config.runBuildRunner()) {
    case 'never':
      return [NO_BUILD];
    case 'always':
      return ['-b'];
    case 'ask': {
      const pick = await vscode.window.showInformationMessage(
        `FRX: run build_runner after ${command}?`,
        {
          modal: true,
          detail:
            'It regenerates the code the change needs. Set frx.runBuildRunner to always or never to stop asking.',
        },
        'Run build_runner',
        'Skip',
      );
      if (pick === undefined) return null;
      return pick === 'Run build_runner' ? ['-b'] : [NO_BUILD];
    }
  }
}

/** What became of the build, from the changeset's own account of it. */
function buildOutcome(command: string, plan: WritePlan, res: RunResult, watching: boolean): Written['build'] {
  if (plan.build?.handedToWatch) return 'watch';
  // The one failure a write reports after applying: the build failed, or its
  // `dart` could not be started — which the report may give as not having run.
  if (res.code !== 0) return 'failed';
  if (plan.build?.ran) return 'generated';
  // The CLI finds a watch by scanning processes; the editor also knows its
  // own. Only a command with a build step has code for it to regenerate.
  if (watching && builds(command)) return 'watch';
  return 'none';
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
      warnWithOutput(`FRX: ${did}, but build_runner failed — see the FRX output.`);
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
