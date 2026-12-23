// What tells a session its project changed on disk or in the editor: the folder
// watchers over the packages the graph reads, and the editor's own file events.
import * as path from 'path';
import * as vscode from 'vscode';

import { LAYOUT, MARKER_PATH } from './generated/contract';
import * as paths from './paths';
import { isGenerated } from './refresh';

/**
 * Auto-refresh on external edits: the tree, the Map and the doctor findings
 * depend on sources that also change outside the extension (manual edits,
 * git checkouts). Watch what the graph reads and fold event bursts into one
 * debounced refresh.
 *
 * **What the graph reads is every package's `lib/`**, not the state, the
 * router and the connectors alone: the persistor (`persistor.dart`) restores
 * slices, the pages and what they build live in `ui`, and a consumer
 * anywhere in `app` dispatches. Watching three folders left an edit to any
 * of those drawn the old way until something inside the three changed too.
 *
 * The patterns match **entries, not just Dart files**, and that is the point
 * rather than laziness. A substate *is* a directory, so the change that
 * resolves a finding about one is often the directory going away — and a
 * deleted folder is reported as itself, which a `.dart` glob cannot match
 * because a folder has no `.dart` suffix. Watching only files left the
 * Problems panel asserting a substate was still unwired after it had been
 * deleted in the Explorer, with nothing but the tree's ⟳ to correct it. So
 * an entry counts when it is Dart source or has no extension — a folder —
 * and a translation file or an asset beside the code does not.
 *
 * `build_runner` output is the exception, dropped by name: a cycle writes
 * dozens of files and each re-read the graph and re-ran the audit. What a
 * cycle changes arrives once instead, through the watch's `onBuilt`.
 *
 * The packages are the CLI's, through the contract: the ones its layout
 * puts the state, the router the marker names, the connectors and the pages
 * in.
 */
export function watchSources(root: string, changed: () => void): vscode.Disposable[] {
  const onFsEvent = (uri: vscode.Uri) => {
    if (feedsGraph(uri.fsPath)) changed();
  };
  const out: vscode.Disposable[] = [];
  for (const lib of packageLibs()) {
    const watcher = vscode.workspace.createFileSystemWatcher(
      new vscode.RelativePattern(root, `${lib}/**`),
    );
    watcher.onDidCreate(onFsEvent);
    watcher.onDidChange(onFsEvent);
    watcher.onDidDelete(onFsEvent);
    out.push(watcher);
  }
  // And the same thing again from the other side. The globs above depend on
  // the OS watcher reporting a recursively deleted folder at all, which is the
  // case it is worst at; these fire for operations performed *through* VSCode
  // — deleting a substate folder in the Explorer, most of all — with no glob
  // to match and no watcher to miss them. Both paths are wanted: the watcher
  // sees what happens outside the editor (a git checkout), these see what
  // happens inside it.
  // Anything of the project's counts here, not only what the graph reads:
  // the audit also reads the flow docs, the skills and the pubspecs.
  const inProject = (uris: readonly vscode.Uri[]): void => {
    if (uris.some((u) => paths.contains(root, u.fsPath) && !isGenerated(u.fsPath))) {
      changed();
    }
  };
  out.push(
    vscode.workspace.onDidDeleteFiles((e) => inProject(e.files)),
    vscode.workspace.onDidCreateFiles((e) => inProject(e.files)),
    vscode.workspace.onDidRenameFiles((e) => inProject(e.files.map((f) => f.newUri))),
  );
  return out;
}

/**
 * The `lib/` folders of the packages the layout names — `<package>/lib`, off
 * each place the contract says something lives — once each.
 */
function packageLibs(): string[] {
  const places = [LAYOUT.redux, LAYOUT.connectors, LAYOUT.pages, path.posix.dirname(MARKER_PATH)];
  return [...new Set(places.map((dir) => dir.split('/').slice(0, 2).join('/')))];
}

/**
 * Whether a change to [file], somewhere under a package's `lib/`, can change
 * the graph: Dart source that is not build output, or an entry with no
 * extension — a folder, which is how a deleted substate or page is reported.
 */
function feedsGraph(file: string): boolean {
  if (isGenerated(file)) return false;
  return file.endsWith('.dart') || path.extname(file) === '';
}
