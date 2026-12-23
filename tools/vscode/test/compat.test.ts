import { reset, stub, vscode } from './helpers';
import { test, beforeEach } from 'node:test';
import * as assert from 'node:assert';
import frx = require('../src/frx');
import versions = require('../src/versions');

/// The CLI and the extension ship on one tag. What this pins is how the editor
/// tells when they have parted — a Marketplace update on a machine whose binary
/// was never re-installed, or the reverse.

beforeEach(reset);

test('the same major.minor is the same pair, whatever the patch', () => {
  assert.strictEqual(versions.compatibility('0.3.5', '0.3.5'), 'same');
  assert.strictEqual(versions.compatibility('0.3.9', '0.3.5'), 'same', 'a patch apart is the same contract');
  assert.strictEqual(versions.compatibility('0.3.5-dev', '0.3.5'), 'same', 'a prerelease suffix is not a difference');
  assert.strictEqual(versions.compatibility('v0.3.5', '0.3.5'), 'same', 'a leading v is spelling');
});

test('a CLI behind the extension is cli-older, whichever component moved', () => {
  assert.strictEqual(versions.compatibility('0.3.5', '0.4.0'), 'cli-older');
  assert.strictEqual(versions.compatibility('0.9.0', '1.0.0'), 'cli-older', 'a major bump outranks a higher minor');
});

test('a CLI ahead of the extension is cli-newer', () => {
  assert.strictEqual(versions.compatibility('0.4.0', '0.3.5'), 'cli-newer');
  assert.strictEqual(versions.compatibility('1.0.0', '0.9.0'), 'cli-newer');
});

test('a version nobody can parse claims nothing', () => {
  // A mismatch that cannot be shown should not be warned about.
  assert.strictEqual(versions.compatibility('unknown', '0.3.5'), 'same');
  assert.strictEqual(versions.compatibility('0.3.5', ''), 'same');
});

test('the extension version comes off the running extension, never a constant', () => {
  assert.strictEqual(
    versions.extensionVersion({ extension: { packageJSON: { version: '9.9.9' } } } as never),
    '9.9.9',
  );
  assert.strictEqual(versions.extensionVersion({} as never), null);
});

const installed = {
  cmd: '/home/dev/.frx/bin/frx',
  baseArgs: [],
  label: 'frx',
  source: 'installed' as const,
  version: '0.3.4',
};

test('a CLI behind the extension is named, and "Upgrade frx" runs the upgrade on it', async () => {
  const warnings: string[] = [];
  let answer: string | undefined = 'Upgrade frx';
  stub(vscode.window, 'showWarningMessage', async (m: string) => (warnings.push(m), answer));
  const upgraded: unknown[][] = [];
  stub(frx, 'runWithProgress', async (_title: string, inv: unknown, args: string[]) => {
    upgraded.push([inv, args]);
    return { code: 0, stdout: 'frx upgraded to 0.4.0', stderr: '' };
  });
  const ctx = { extension: { packageJSON: { version: '0.4.0' } } } as any;

  // `frx.path` names a file; nothing proved its version, so nothing is claimed.
  await versions.noteCompatibility(ctx, { cmd: '/opt/frx', baseArgs: [], label: 'x', source: 'configured' });
  assert.deepStrictEqual(warnings, []);

  await versions.noteCompatibility(ctx, installed);
  assert.match(warnings[0], /frx CLI is 0\.3\.4 and this extension is 0\.4\.0/);
  assert.deepStrictEqual(upgraded, [[installed, ['upgrade']]]);

  // An upgrade is worth one more look: the pair may still not match. Waved
  // away, it is not said again.
  answer = undefined;
  await versions.noteCompatibility(ctx, installed);
  await versions.noteCompatibility(ctx, installed);
  assert.strictEqual(warnings.length, 2, 'once per session, and once after an upgrade');
});
