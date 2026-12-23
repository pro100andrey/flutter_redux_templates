// Where the documents handed to the markdown preview are written: the Flow
// view's diagrams and the plans.
import type * as vscode from 'vscode';

/**
 * Where the scratch document goes: this workspace's storage, falling back to
 * the shared one when there is none (both views need an open monorepo, so the
 * fallback is a guard rather than a path anyone takes).
 */
export function scratchDir(context: vscode.ExtensionContext): vscode.Uri {
  return context.storageUri ?? context.globalStorageUri;
}
