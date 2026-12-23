// FRX Map — the page's entry: draws the picture `src/map/picture.ts` folded out
// of the wiring graph, handed over in the `#picture` JSON block, and redraws it
// when the editor sends a newer one or the panel is resized. Loaded after the
// scripts it calls into (see state.ts).

/**
 * Draw [next] into the page as it stands.
 *
 * How the page refreshes. It used to be reloaded whole for every change the
 * editor saw — a new document, so the scroll went back to the top, every
 * list of actions folded back to its count, and the page flashed while it
 * loaded, on each save of a reducer body. Drawn in place, what the reader
 * did to the picture stays: the scroll, the folds, the open lists and the
 * pinned row, unless the row itself is gone.
 */
function render(next: Drawable): void {
  data = next;
  nodes.clear();
  builderOf.clear();
  boxes.clear();
  index(data.actors.concat(data.state), null);
  if (pinned !== null && !nodes.has(pinned)) {
    pinned = null;
    remember();
  }
  if (focused !== null && !nodes.has(focused)) focused = null;
  fill('actors', data.actors);
  fill('state', data.state);
  fit();
  draw();
  showGaps();
  const shown = new Set(nodes.keys());
  seen = (id) => shown.has(id);
}

/**
 * Pin the row [id] and bring it into view — what "Map" on a tree row asks for.
 * A row inside folded regions is unfolded first: folded away it has no box.
 */
function show(id: string): void {
  let unfolded = false;
  for (let b = builderOf.get(id); b; b = builderOf.get(b)) unfolded = folded.delete(b) || unfolded;
  if (unfolded) render(data);
  const box = boxes.get(id);
  if (!box) return;
  focused = null;
  pinned = id;
  remember();
  applyFocus();
  box.scrollIntoView({ block: 'center' });
}

render(data);
// Once per frame: a drag of the panel's edge fires far more often than that, and
// each draw lays the page out.
let resizing = 0;
window.addEventListener('resize', () => {
  cancelAnimationFrame(resizing);
  resizing = requestAnimationFrame(draw);
});
focusOnHover();
window.addEventListener('message', (event: MessageEvent<EditorMessage>) => {
  if (event.data?.type === 'picture') render(event.data.picture);
  else if (event.data?.type === 'show') show(event.data.id);
});
byId('refresh').addEventListener('click', () => vscode.postMessage({ type: 'refresh' }));
