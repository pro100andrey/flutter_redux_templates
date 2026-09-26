// The context every command handler receives.
//
// Activation owns three long-lived services and the post-change refresh; rather
// than importing activation's mutable module state (which would couple every
// command to the entrypoint), they are bundled here and passed down. `watch` and
// `doctor` are null outside our monorepo, and are declared readonly because
// activation exposes them as getters — a command captured before the monorepo
// branch runs still sees the live instances.
import type * as vscode from 'vscode';

import type { FrxDoctor } from './doctor';
import type { Target } from './project';
import type { AppGraph } from './queries';
import type { FrxWatch } from './watch';

export interface App {
  context: vscode.ExtensionContext;
  readonly watch: FrxWatch | null;
  readonly doctor: FrxDoctor | null;
  /** Refresh the tree and re-run doctor into the Problems panel. */
  refresh: () => void;
  /**
   * The app's graph for [target], for a picker to list: the live session's —
   * read once per change and shared with the tree and the Map — when [target]
   * is the session's project, and read afresh when a command acts on another
   * (a file of a second project open in the editor).
   */
  graph: (target: Target) => Promise<AppGraph | null>;
}
