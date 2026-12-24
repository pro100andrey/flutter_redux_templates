// CodeLens for the monorepo's conventional files — actions right where you
// read the code:
//   • `redux/<sub>/models/<sub>_state.dart`  → "⚡ Add action…" above the class
//   • `app/lib/connectors/<x>_page_connector.dart` → "Open page" · "Flow"
//   • `app/lib/connectors/<x>_connector.dart` → "Open widget"
//   • `ui/lib/pages/<x>_page.dart`           → "Open connector"
//   • `ui/lib/**/<x>.dart`                   → "Open connector", when one exists
// Pure path/regex derivation — no CLI calls, so lenses are instant. The one
// read beyond the path is the widget connector's own imports: which widget it
// wraps is stated there and nowhere else, since `add-widget -k field` puts
// `Pin` in `pin_form_field.dart` and `list-widget-dirs` puts it in any folder.
//
// **The layout comes from `LAYOUT`, not from here.** Those three shapes were
// spelled out in four regexes and two `path.join`s, which is the same copy of
// the CLI's contract that `--kind` used to be — and the quietest one: a
// directory renamed in Dart does not break this file, it just stops the lens
// appearing, on a provider nobody thinks to test after moving a folder.
//
// Unconditional. The setting that used to gate them added only the granularity of
// hiding frx's lenses while keeping Dart's — the editor's own global lens setting
// already hides every provider's — and nobody asked for it. That granularity is a
// real capability being dropped, deliberately.
import * as fs from 'fs';
import * as path from 'path';
import * as vscode from 'vscode';

import { LAYOUT } from './generated/contract';
import * as naming from './naming';

/** Escapes a LAYOUT literal so it can be embedded in a RegExp source. */
function escaped(literal: string): string {
  return literal.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

/** A `LAYOUT` directory as a platform path under `root`. */
function dirOf(root: string, slashed: string): string {
  return path.join(root, ...slashed.split('/'));
}

/** The last segment of a `LAYOUT` directory, for matching a path tail. */
function leafOf(slashed: string): string {
  return slashed.slice(slashed.lastIndexOf('/') + 1);
}

/**
 * A file under the `LAYOUT` directory `slashed`: the project it is in, captured
 * first, then `rest`.
 */
function under(slashed: string, rest: string): RegExp {
  const dir = slashed.split('/').map(escaped).join(`\\${path.sep}`);
  return new RegExp(`^(.*)\\${path.sep}${dir}\\${path.sep}${rest}$`);
}

/** The Range of the first line `pattern` matches in `text`, or line 0 as a fallback. */
function classRange(document: vscode.TextDocument, text: string, pattern: RegExp): vscode.Range {
  const m = pattern.exec(text);
  const pos = m ? document.positionAt(m.index) : new vscode.Position(0, 0);
  return new vscode.Range(pos, pos);
}

/** `^class <name>` (or `abstract class`), for `classRange`. */
function classPattern(namePattern: string): RegExp {
  return new RegExp(`^(?:abstract\\s+)?class\\s+${namePattern}`, 'm');
}

/** Any state class — the one pattern that does not depend on the file. */
const STATE_CLASS = classPattern('\\w+State');

// The path shapes, compiled once: `provideCodeLenses` runs on every edit of
// every Dart document. Each but the state's captures the project the file is
// in, which is where its counterpart is — not the window's project, when two
// are open.
const STATE_FILE = new RegExp(
  `\\${path.sep}${leafOf(LAYOUT.redux)}\\${path.sep}([a-z0-9_]+)\\${path.sep}${escaped(LAYOUT.stateDir)}\\${path.sep}\\1${escaped(LAYOUT.stateSuffix)}$`,
);
const CONNECTOR_FILE = under(LAYOUT.connectors, `(\\w+)${escaped(LAYOUT.connectorSuffix)}`);
const WIDGET_CONNECTOR_FILE = under(LAYOUT.connectors, `(\\w+)${escaped(LAYOUT.widgetConnectorSuffix)}`);
const PAGE_FILE = under(LAYOUT.pages, `(\\w+)${escaped(LAYOUT.pageSuffix)}`);
/** Any Dart file of the ui package, in any folder of it. */
const UI_FILE = under(LAYOUT.ui, `(?:.*\\${path.sep})?([^\\${path.sep}]+)\\.dart`);

export class FrxLensProvider implements vscode.CodeLensProvider {
  provideCodeLenses(document: vscode.TextDocument): vscode.CodeLens[] {
    const file = document.uri.fsPath;
    // The text, read once and only on a branch that needs it. The editor joins
    // the document's lines on the first `getText()` of a version; a ui file
    // with no connector — most of them — never asks, and a page connector
    // asks once for its two lenses rather than once each.
    let text: string | undefined;
    const textOf = () => (text ??= document.getText());

    // Substate state model → Add action… (pre-filled with the substate).
    const state = file.match(STATE_FILE);
    if (state) {
      const field = naming.camelOf(state[1]);
      const range = classRange(document, textOf(), STATE_CLASS);
      return [
        new vscode.CodeLens(range, {
          title: '$(zap) Add action…',
          command: 'frx.addAction',
          arguments: [{ frxName: field }],
        }),
        new vscode.CodeLens(range, {
          title: '$(add) Add field…',
          command: 'frx.addField',
          arguments: [{ frxName: field }],
        }),
      ];
    }

    // Page connector → its dumb page, plus a diagram of what it dispatches.
    const connector = file.match(CONNECTOR_FILE);
    if (connector) {
      const [, root, stem] = connector;
      const className = `${naming.pascalOf(stem)}PageConnector`;
      const page = path.join(dirOf(root, LAYOUT.pages), `${stem}${LAYOUT.pageSuffix}`);
      const range = classRange(document, textOf(), classPattern(className));
      return [
        ...this._openLens(() => range, page, 'Open page'),
        new vscode.CodeLens(range, {
          title: '$(git-merge) Flow',
          command: 'frx.flow',
          arguments: [{ frxName: stem }],
        }),
      ];
    }
    // Widget connector → the widget it wraps. No Flow: `frx flow` walks a page.
    // Tested after the page connector, whose suffix this one is a tail of.
    const widgetConnector = file.match(WIDGET_CONNECTOR_FILE);
    if (widgetConnector) {
      const [, root, stem] = widgetConnector;
      const widget = this._widgetOf(textOf(), root, stem);
      if (!widget) return [];
      const className = `${naming.pascalOf(stem)}Connector`;
      return this._openLens(
        () => classRange(document, textOf(), classPattern(className)),
        widget,
        'Open widget',
      );
    }
    const page = file.match(PAGE_FILE);
    if (page) {
      const [, root, stem] = page;
      const conn = path.join(dirOf(root, LAYOUT.connectors), `${stem}${LAYOUT.connectorSuffix}`);
      return this._openLens(
        () => classRange(document, textOf(), classPattern(`${naming.pascalOf(stem)}Page`)),
        conn,
        'Open connector',
      );
    }
    // Any other file of the ui package → its connector, when one is named for
    // it. The reverse of "Open widget", by path alone: `<stem>_connector.dart`
    // is what `add-connector` writes, so a widget whose class carries a kind
    // suffix (`PinFormField` for `pin`) gets no lens here — the connector's own
    // import is the only place that pairing is stated, and this file is not it.
    const ui = file.match(UI_FILE);
    if (ui) {
      const [, root, stem] = ui;
      const conn = path.join(dirOf(root, LAYOUT.connectors), `${stem}${LAYOUT.widgetConnectorSuffix}`);
      return this._openLens(
        () => classRange(document, textOf(), classPattern(naming.pascalOf(stem))),
        conn,
        'Open connector',
      );
    }

    return [];
  }

  /**
   * The ui file a widget connector wraps, read off its imports — or null.
   *
   * The import whose basename is the connector's stem, when there is one:
   * `status_bar_connector.dart` imports `package:ui/console/status_bar.dart`
   * beside a dialog it also uses. Failing that, the one whose class the
   * connector constructs: `-k field` over a stem of `pin` builds
   * `PinFormField` out of `pin_form_field.dart`, beside the
   * `models/value_changed.dart` its view-model names. Failing that, the only
   * `package:ui/` import, if there is only one. Anything else is a guess, and
   * the lens is not shown rather than shown wrong.
   */
  private _widgetOf(text: string, root: string, stem: string): string | null {
    const imports = [...text.matchAll(/^import\s+'package:ui\/([^']+\.dart)'/gm)].map((m) => m[1]);
    const named = imports.find((p) => p.endsWith(`/${stem}.dart`) || p === `${stem}.dart`);
    const built = imports.filter((p) =>
      new RegExp(`\\b${naming.pascalOf(path.posix.basename(p, '.dart'))}\\(`).test(text),
    );
    const only = (found: string[]) => (found.length === 1 ? found[0] : undefined);
    const chosen = named ?? only(built) ?? only(imports);
    if (!chosen) return null;
    return path.join(dirOf(root, LAYOUT.ui), ...chosen.split('/'));
  }

  /**
   * A "jump to counterpart" lens, only when the counterpart exists.
   *
   * The range is asked for after the check, not before: most files of the ui
   * package have no connector, and the class search over the document is only
   * worth running for the ones that do.
   */
  private _openLens(rangeOf: () => vscode.Range, target: string, title: string): vscode.CodeLens[] {
    if (!fs.existsSync(target)) return [];
    return [
      new vscode.CodeLens(rangeOf(), {
        title: `$(go-to-file) ${title}`,
        command: 'vscode.open',
        arguments: [vscode.Uri.file(target)],
      }),
    ];
  }
}
