import assert from 'node:assert/strict';
import { execFile } from 'node:child_process';
import { mkdtemp, readFile, rm, writeFile } from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { promisify } from 'node:util';
import test from 'node:test';
import { developmentProjectRef, validatePublicClient } from './prepare-config.mjs';

// Synthetic values only. Key-shaped strings are assembled at run time so the
// source holds no credential-shaped literal.
const script = path.join(path.dirname(fileURLToPath(import.meta.url)), 'prepare-config.mjs');
const run = promisify(execFile);
const productionRef = 'abcdefghijklmnopqrst';
const otherRef = 'tsrqponmlkjihgfedcba';
const publishable = suffix => ['sb', 'publishable', `synthetic${suffix}`].join('_');
const secret = ['sb', 'secret', 'syntheticValue'].join('_');
const jwt = claims =>
  [{ alg: 'HS256', typ: 'JWT' }, claims].map(part => Buffer.from(JSON.stringify(part)).toString('base64url')).join('.') +
  '.c2lnbmF0dXJl';
const urlFor = ref => `https://${ref}.supabase.co`;
const developmentKey = publishable('DevelopmentKey');

function check(environment, projectRef, config) {
  return validatePublicClient({ environment, projectRef, config, developmentPublishableKey: developmentKey });
}

test('development is accepted with the development project', () => {
  const config = { SUPABASE_URL: urlFor(developmentProjectRef), SUPABASE_PUBLISHABLE_KEY: developmentKey };
  assert.equal(check('development', undefined, config), developmentProjectRef);
  assert.equal(check('development', developmentProjectRef, config), developmentProjectRef);
  const anon = { ...config, SUPABASE_PUBLISHABLE_KEY: jwt({ role: 'anon', ref: developmentProjectRef }) };
  assert.equal(check('development', undefined, anon), developmentProjectRef);
});

test('production is accepted only when named explicitly with its ref', () => {
  const config = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: publishable('ProductionKey') };
  assert.equal(check('production', productionRef, config), productionRef);
  const anon = { ...config, SUPABASE_PUBLISHABLE_KEY: jwt({ role: 'anon', ref: productionRef }) };
  assert.equal(check('production', productionRef, anon), productionRef);
  assert.throws(() => check('production', undefined, config), /^Error: PROJECT_REF_REQUIRED$/);
  assert.throws(() => check(undefined, productionRef, config), /^Error: ENVIRONMENT_REQUIRED$/);
  assert.throws(() => check('staging', productionRef, config), /^Error: ENVIRONMENT_REQUIRED$/);
  assert.throws(() => check('production', 'Not-A-Ref', config), /^Error: PROJECT_REF_INVALID$/);
});

test('development never accepts a production project', () => {
  const config = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: publishable('ProductionKey') };
  assert.throws(() => check('development', undefined, config), /^Error: PROJECT_URL_MISMATCH$/);
  assert.throws(() => check('development', productionRef, config), /^Error: DEVELOPMENT_PROJECT_REQUIRED$/);
});

test('a production request with development values is refused', () => {
  const development = { SUPABASE_URL: urlFor(developmentProjectRef), SUPABASE_PUBLISHABLE_KEY: developmentKey };
  assert.throws(() => check('production', developmentProjectRef, development), /^Error: DEVELOPMENT_PROJECT_REFUSED$/);
  assert.throws(() => check('production', productionRef, development), /^Error: DEVELOPMENT_PROJECT_REFUSED$/);
  const developmentKeyOnly = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: developmentKey };
  assert.throws(() => check('production', productionRef, developmentKeyOnly), /^Error: DEVELOPMENT_PROJECT_REFUSED$/);
});

test('a key that does not match the project is refused', () => {
  const config = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: jwt({ role: 'anon', ref: otherRef }) };
  assert.throws(() => check('production', productionRef, config), /^Error: PROJECT_KEY_MISMATCH$/);
  const url = { SUPABASE_URL: urlFor(otherRef), SUPABASE_PUBLISHABLE_KEY: publishable('ProductionKey') };
  assert.throws(() => check('production', productionRef, url), /^Error: PROJECT_URL_MISMATCH$/);
});

test('service_role and secret keys are refused', () => {
  for (const key of [jwt({ role: 'service_role', ref: productionRef }), secret]) {
    const config = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: key };
    assert.throws(() => check('production', productionRef, config), /^Error: SECRET_KEY_REFUSED$/);
  }
  const authenticated = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: jwt({ role: 'authenticated', ref: productionRef }) };
  assert.throws(() => check('production', productionRef, authenticated), /^Error: PUBLIC_CLIENT_KEY_REQUIRED$/);
});

test('missing or unsafe values are refused', () => {
  const key = publishable('ProductionKey');
  assert.throws(() => check('production', productionRef, null), /^Error: CONFIGURATION_REQUIRED$/);
  assert.throws(() => check('production', productionRef, { SUPABASE_PUBLISHABLE_KEY: key }), /^Error: SUPABASE_URL_REQUIRED$/);
  assert.throws(() => check('production', productionRef, { SUPABASE_URL: urlFor(productionRef) }), /^Error: PUBLIC_CLIENT_KEY_REQUIRED$/);
  for (const url of [`http://${productionRef}.supabase.co`, `https://${productionRef}.supabase.co/`, `https://${productionRef}.example.com`]) {
    assert.throws(() => check('production', productionRef, { SUPABASE_URL: url, SUPABASE_PUBLISHABLE_KEY: key }));
  }
  assert.throws(() => check('production', productionRef, { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_x' }), /^Error: PUBLIC_CLIENT_KEY_REQUIRED$/);
});

async function cli(t, args, config) {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'jentra-sales-config-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  if (config) await writeFile(path.join(directory, 'input.json'), JSON.stringify(config));
  try {
    const { stdout } = await run(process.execPath, [script, ...args], { cwd: directory });
    return { ok: true, stdout, written: JSON.parse(await readFile(path.join(directory, 'build/sales-release/public-client.json'), 'utf8')) };
  } catch (error) {
    return { ok: false, stderr: error.stderr };
  }
}

test('the command writes only the two public values and logs no key', async t => {
  const key = publishable('ProductionKey');
  const result = await cli(t, ['--environment', 'production', '--project-ref', productionRef, '--input', 'input.json'], {
    SUPABASE_URL: urlFor(productionRef),
    SUPABASE_PUBLISHABLE_KEY: key,
    SERVER_ONLY_VALUE: 'synthetic',
  });
  assert.equal(result.ok, true);
  assert.deepEqual(result.written, { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: key });
  assert.match(result.stdout, /production public client configuration for abcdefghijklmnopqrst/);
  assert.doesNotMatch(result.stdout, /sb_publishable/);
});

test('the command keeps the development default input file', async t => {
  const directory = await mkdtemp(path.join(os.tmpdir(), 'jentra-sales-config-'));
  t.after(() => rm(directory, { recursive: true, force: true }));
  await writeFile(
    path.join(directory, '.env.production.json'),
    JSON.stringify({ SUPABASE_URL: urlFor(developmentProjectRef), SUPABASE_PUBLISHABLE_KEY: developmentKey }),
  );
  const { stdout } = await run(process.execPath, [script, '--environment', 'development'], { cwd: directory });
  assert.match(stdout, /development public client configuration for xpdoufauvrbdmxgngetv/);
});

test('the command refuses to run without an environment, a production ref or a production input', async t => {
  const config = { SUPABASE_URL: urlFor(productionRef), SUPABASE_PUBLISHABLE_KEY: publishable('ProductionKey') };
  for (const [args, code] of [
    [['input.json'], 'ENVIRONMENT_REQUIRED'],
    [['--environment', 'production', '--input', 'input.json'], 'PROJECT_REF_REQUIRED'],
    [['--environment', 'production', '--project-ref', productionRef], 'INPUT_FILE_REQUIRED'],
  ]) {
    const result = await cli(t, args, config);
    assert.equal(result.ok, false);
    assert.equal(result.stderr.trim(), code);
  }
});

test('the checked-in development defines would be refused for production', async t => {
  const repoRoot = path.resolve(path.dirname(script), '../..');
  const result = await cli(t, ['--environment', 'production', '--project-ref', productionRef, '--input', path.join(repoRoot, 'apps/jentra_sales/config/development.json')]);
  assert.equal(result.ok, false);
  assert.equal(result.stderr.trim(), 'DEVELOPMENT_PROJECT_REFUSED');
});
