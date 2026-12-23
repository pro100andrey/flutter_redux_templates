import './helpers';
import { test } from 'node:test';
import * as assert from 'node:assert';
import { applyDiff, drift, isGenerated, planFiles, planGroups, summarize } from '../src/plan_files';
import { parseWritePlan } from '../src/queries';
import type { PlanChange, WritePlan } from '../src/queries';

/// What a plan is made of, before anything draws it: one entry per file, what
/// happens to it, and its text after — which the CLI says only as a diff.

const STATE = '/repo/business/lib/redux/theme/models/theme_state.dart';
const MOVED = '/repo/business/lib/redux/app_theme/models/app_theme_state.dart';

const plan: WritePlan = {
  command: 'rename',
  applied: false,
  changes: [
    { op: 'edit', path: STATE, diff: '--- a\n+++ b\n@@ -1,2 +1,2 @@\n-class ThemeState {}\n+class AppThemeState {}\n x\n' },
    {
      op: 'edit',
      path: '/repo/business/lib/redux/app_state.dart',
      diff: '--- a\n+++ b\n@@ -1,1 +1,1 @@\n-  ThemeState theme,\n+  AppThemeState appTheme,\n',
    },
    { op: 'edit', path: '/repo/app/lib/run_env.dart', diff: '@@ -1,1 +1,2 @@\n a\n+b\n' },
    { op: 'move', from: STATE, path: MOVED },
    { op: 'delete', path: '/repo/business/lib/redux/theme/models/theme_state.freezed.dart' },
  ],
};

test('a file edited and then moved is one file, with its edit', () => {
  const files = planFiles(plan.changes, '/repo');
  assert.strictEqual(files.length, 4);
  assert.deepStrictEqual(files[0], {
    op: 'move',
    path: 'business/lib/redux/app_theme/models/app_theme_state.dart',
    from: 'business/lib/redux/theme/models/theme_state.dart',
    disk: STATE,
    diffs: [plan.changes[0].diff],
    lines: 1,
  });
});

test('files are grouped by what happens to them, the edits by package', () => {
  const groups = planGroups(planFiles(plan.changes, '/repo'));
  assert.deepStrictEqual(
    groups.map((g) => [g.title, g.files.map((f) => f.path.split('/').pop())]),
    [
      ['Moved', ['app_theme_state.dart']],
      ['Edited in business', ['app_state.dart']],
      ['Edited in app', ['run_env.dart']],
      ['Deleted', ['theme_state.freezed.dart']],
    ],
  );
});

test('an operation the format grows later is named, not mangled', () => {
  // Compatibility is additive-only: a consumer must not choke on a field — or an
  // operation — it does not recognise.
  const later = [{ op: 'transmute' as any, path: '/repo/pubspec.yaml' }];
  assert.strictEqual(summarize(later), '1 transmute');
  assert.strictEqual(planGroups(planFiles([...later, ...plan.changes], '/repo')).at(-1)!.title, 'transmute');
});

test('what build_runner writes is known by its name', () => {
  const generated = (path: string) => isGenerated(planFiles([{ op: 'delete', path }], '/repo')[0]);
  assert.ok(generated('/repo/a.freezed.dart'));
  assert.ok(generated('/repo/app_router.gr.dart'));
  assert.ok(!generated('/repo/freezed.dart'));
});

test('a diff applied gives the text after', () => {
  const before = ['a', 'b', 'c', 'd', 'e', 'f', 'g', ''].join('\n');
  const diff = '--- a/x\n+++ b/x\n@@ -1,3 +1,3 @@\n a\n-b\n+B\n c\n@@ -6,2 +6,3 @@\n f\n+f2\n g\n';
  assert.strictEqual(applyDiff(before, diff), ['a', 'B', 'c', 'd', 'e', 'f', 'f2', 'g', ''].join('\n'));
  // A hunk of no lines before sits after the one it names; a new file starts from nothing.
  assert.strictEqual(applyDiff('a\nb\n', '@@ -1,0 +2,1 @@\n+x\n'), 'a\nx\nb\n');
  assert.strictEqual(applyDiff('', '@@ -0,0 +1,1 @@\n+x\n'), 'x\n');
  assert.strictEqual(applyDiff('a\r\nb\r\n', '@@ -1,2 +1,2 @@\n a\n-b\n+c\n'), 'a\r\nc\n', 'a CRLF file still fits');
});

test('a line that only looks like a header is a line of the file', () => {
  assert.strictEqual(applyDiff('-- x\ny\n', '--- a\n+++ b\n@@ -1,2 +1,2 @@\n--- x\n+++ z\n y\n'), '++ z\ny\n');
});

test('a diff that does not fit the file says so rather than guessing', () => {
  assert.strictEqual(applyDiff('a\nOTHER\n', '@@ -1,2 +1,2 @@\n a\n-b\n+c\n'), null);
  assert.strictEqual(applyDiff('a\n', '@@ -9,1 +9,1 @@\n-b\n+c\n'), null);
});

test('the summary counts by operation, and reads', () => {
  assert.strictEqual(summarize(plan.changes), '3 files edited · 1 file moved · 1 file deleted');
  assert.strictEqual(summarize([]), 'Nothing to do');
  assert.strictEqual(
    summarize([{ op: 'delete-directory' }, { op: 'edit' }, { op: 'edit' }]),
    '1 folder deleted · 2 files edited',
  );
});

test('drift: the applied changeset is compared with the one that was shown', () => {
  assert.strictEqual(drift(plan.changes, plan.changes), null);
  // Re-derivation over changed neighbouring lines is the point of re-deriving,
  // so a differing diff over an identical file set is not drift.
  const restated = plan.changes.map((c) => ({ ...c, diff: c.diff && `${c.diff}\n+ // later` }));
  assert.strictEqual(drift(plan.changes, restated), null);
  // A file that was not in the plan is.
  const extra: PlanChange[] = [...plan.changes, { op: 'edit', path: '/repo/app/lib/router.dart' }];
  assert.strictEqual(
    drift(plan.changes, extra),
    '4 files edited · 1 file moved · 1 file deleted, where the plan showed ' +
      '3 files edited · 1 file moved · 1 file deleted',
  );
});

test('parseWritePlan: reads the changeset, and rejects anything else', () => {
  const parsed = parseWritePlan(JSON.stringify(plan));
  assert.strictEqual(parsed?.changes.length, 5);
  assert.strictEqual(parsed?.applied, false);
  // The human report, which is what this used to re-parse.
  assert.strictEqual(parseWritePlan('Files:\n  move a → b\n'), null);
  assert.strictEqual(parseWritePlan('{}'), null);
  assert.strictEqual(parseWritePlan(''), null);
  // An apply says what it did on the way, on the same stream, before the
  // changeset; the changeset is the last line.
  const applied = JSON.stringify({ ...plan, applied: true });
  assert.strictEqual(parseWritePlan(`  ✓ docs/flows refreshed (3 file(s))\n${applied}\n`)?.applied, true);
});

test('parseWritePlan: an unknown field is carried, not rejected', () => {
  const parsed = parseWritePlan(
    JSON.stringify({ command: 'rename', applied: false, changes: [], somethingNew: 42 }),
  );
  assert.ok(parsed, 'additive-only means a new field must not break the read');
});
