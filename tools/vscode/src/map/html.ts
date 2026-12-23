// The HTML the Map's webview is loaded with: the page's skeleton with the
// picture embedded, and the sentence shown when there is none. Pure.
import * as crypto from 'crypto';

import type { Drawable, Picture } from '../page/picture';

/** What a Map whose first read failed shows: a sentence, and nothing to run. */
export function unreadableHtml(): string {
  return `<!DOCTYPE html>
<html>
<head>
<meta charset="utf-8" />
<meta http-equiv="Content-Security-Policy" content="default-src 'none';" />
</head>
<body>
  <p>frx could not read the app graph, so there is no picture to draw. The FRX output says why; run “FRX: Map” again once it is fixed.</p>
</body>
</html>`;
}

/**
 * The page's scripts under `media/map/`, in the order they load: they share one
 * global scope, and the last one draws.
 */
export const PAGE_SCRIPTS = [
  'state.js',
  'relations.js',
  'rows.js',
  'wires.js',
  'board.js',
  'card.js',
  'routes.js',
  'flow.js',
  'find.js',
  'map.js',
];

/** The URIs the page loads its stylesheet and scripts from, as the webview sees them. */
export interface PageAssets {
  css: string;
  js: readonly string[];
  /**
   * The origin the webview may load resources from — `webview.cspSource`. Empty
   * in a test, where nothing is loaded; the policy still names it.
   */
  cspSource: string;
}

/**
 * [data] as the page is handed it, embedded or posted: `crossings` is what the
 * ordering achieved, which the tests assert and the drawing has no use for.
 */
export function drawable(data: Picture): Drawable {
  const { crossings: _crossings, ...rest } = data;
  return rest;
}

/**
 * Build the webview HTML: a bar with the three views and the search, the way
 * here, one section per view, and a line at the foot that says in words what the
 * pointer is on.
 *
 * The page's stylesheet and scripts are files under `media/map/`, loaded by URI;
 * this builds the skeleton they attach to and hands them the picture as a JSON
 * block. Pure: the same picture, assets and nonce give the same page, which is
 * what lets a test read it. The nonce is generated when the caller passes none.
 */
export function buildHtml(
  data: Picture,
  assets: PageAssets = { css: 'map.css', js: PAGE_SCRIPTS, cspSource: '' },
  nonce: string = crypto.randomBytes(16).toString('base64'),
): string {
  // Embed as JSON, with `<` neutralized so a value can never close the block.
  const json = JSON.stringify(drawable(data)).replace(/</g, '\\u003c');

  return `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8" />
<meta http-equiv="Content-Security-Policy"
  content="default-src 'none'; style-src ${assets.cspSource}; script-src 'nonce-${nonce}';" />
<link rel="stylesheet" href="${assets.css}" />
</head>
<body>
  <header>
    <div class="tabs" role="tablist">
      <button role="tab" data-tab="state">State</button>
      <button role="tab" data-tab="navigation">Navigation</button>
      <button role="tab" data-tab="flow">Flow</button>
    </div>
    <div class="find">
      <input id="find" type="text" role="combobox" aria-expanded="false" aria-controls="found"
        placeholder="Find a screen, slice, action or field" spellcheck="false" />
      <ul id="found" role="listbox" hidden></ul>
    </div>
    <button id="all" class="quiet" title="Every row at once">All</button>
    <button id="refresh" class="quiet" title="Read the app again" aria-label="Refresh">↻</button>
  </header>
  <nav>
    <button id="back" class="quiet" title="Back (Alt+Left)" aria-label="Back">←</button>
    <ol id="trail"></ol>
    <span class="legend" id="legend"></span>
  </nav>
  <main>
    <section id="card"></section>
    <section id="every">
      <div id="board">
        <div class="col" id="actors"><h2>Screens &amp; actors</h2><div class="rows"></div></div>
        <div class="col" id="state"><h2>State</h2><div class="rows"></div></div>
        <svg id="wires"></svg>
      </div>
      <div id="gaps"></div>
    </section>
    <section id="navigation"></section>
    <section id="flow"></section>
  </main>
  <footer><p id="says" aria-live="polite"></p><button id="source" class="link" hidden>Open source</button></footer>
  <script type="application/json" id="picture" nonce="${nonce}">${json}</script>
  ${assets.js.map((src) => `<script nonce="${nonce}" src="${src}"></script>`).join('\n  ')}
</body>
</html>`;
}
