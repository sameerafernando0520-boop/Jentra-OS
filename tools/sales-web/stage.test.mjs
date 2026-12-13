import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdir, mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import test from 'node:test';
import { promisify } from 'node:util';
import { developmentProjectRef, renderHostingFile } from '../web-hosting/hosting-config.mjs';

const stageScript = path.join(path.dirname(fileURLToPath(import.meta.url)), 'stage.mjs');
const productionRef = 'abcdefghijklmnopqrst';
const run = promisify(execFile);

// A throwaway repository root: stage.mjs writes only under <root>/build/sales-release.
async function fixture(t, ref) {
  const root = await mkdtemp(path.join(os.tmpdir(), 'jentra-sales-stage-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  await mkdir(path.join(root, 'tools/sales-web'), { recursive: true });
  await writeFile(path.join(root, 'tools/sales-web/.firebaserc'), '{"projects":{"default":"jentra-os"}}\n');
  await mkdir(path.join(root, 'build/sales-release'), { recursive: true });
  await mkdir(path.join(root, 'web'));
  await writeFile(path.join(root, 'web/index.html'), '<title>Jentra Sales</title>');
  await writeFile(path.join(root, 'web/main.dart.js'), `const api = "https://${ref}.supabase.co";`);
  const dist = path.join(root, 'dist/Jentra-Sales-0.1.0-1-Development');
  await mkdir(dist, { recursive: true });
  for (const name of ['Jentra-Sales-0.1.0-1-Development-APK.zip', 'checksums.sha256', 'READ-ME.txt']) {
    await writeFile(path.join(dist, name), name);
  }
  return root;
}

const stage = (root, flags) =>
  run(process.execPath, [stageScript, 'build/sales-release/hosting-test', 'web', ...flags], { cwd: root });

test('development stage writes the previous development Hosting config', async t => {
  const root = await fixture(t, developmentProjectRef);
  await stage(root, ['--environment', 'development']);
  const release = path.join(root, 'build/sales-release/hosting-test');
  assert.equal(await readFile(path.join(release, 'firebase.json'), 'utf8'), await renderHostingFile('sales', { environment: 'development' }));
  const manifest = JSON.parse(await readFile(path.join(release, 'public-manifest.json'), 'utf8'));
  assert.equal(manifest.environment, 'development');
  assert.equal(manifest.supabaseProjectRef, developmentProjectRef);
});

test('production stage allows only the named production project', async t => {
  const root = await fixture(t, productionRef);
  await stage(root, ['--environment', 'production', '--project-ref', productionRef]);
  const config = await readFile(path.join(root, 'build/sales-release/hosting-test/firebase.json'), 'utf8');
  assert.equal(config, await renderHostingFile('sales', { environment: 'production', projectRef: productionRef }));
  assert.equal(config.includes(developmentProjectRef), false);
});

for (const [name, ref, flags, code] of [
  ['a missing environment', developmentProjectRef, [], 'ENVIRONMENT_REQUIRED'],
  ['a missing production ref', productionRef, ['--environment', 'production'], 'PROJECT_REF_REQUIRED'],
  ['the development ref for production', developmentProjectRef, ['--environment', 'production', '--project-ref', developmentProjectRef], 'DEVELOPMENT_PROJECT_REFUSED'],
  ['a development build staged for production', developmentProjectRef, ['--environment', 'production', '--project-ref', productionRef], 'BUILD_PROJECT_MISMATCH'],
]) {
  test(`refuses ${name} before writing anything`, async t => {
    const root = await fixture(t, ref);
    await assert.rejects(stage(root, flags), error => error.stderr.includes(code));
    await assert.rejects(readFile(path.join(root, 'build/sales-release/hosting-test/firebase.json')), { code: 'ENOENT' });
  });
}
