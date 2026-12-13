import { readFile, mkdir, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';

// The only hosted development project. Production is never a default: the
// caller names it with --environment production --project-ref <ref>.
export const developmentProjectRef = 'xpdoufauvrbdmxgngetv';
const repoRoot = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const developmentDefinesPath = path.join(repoRoot, 'apps/jentra_sales/config/development.json');

function fail(code) {
  // Codes only: never echo a URL, key or file contents into a log.
  throw new Error(code);
}

function keyClaims(key) {
  const parts = key.split('.');
  if (parts.length !== 3 || parts.some(part => part.length === 0)) return null;
  try {
    const claims = JSON.parse(Buffer.from(parts[1], 'base64url').toString('utf8'));
    return claims && typeof claims === 'object' ? claims : null;
  } catch {
    return null;
  }
}

/**
 * Checks a public Sales client configuration for one explicit environment and
 * returns the project ref it is bound to. Throws an Error whose message is a
 * code, never a value.
 */
export function validatePublicClient({ environment, projectRef, config, developmentPublishableKey }) {
  if (environment !== 'production' && environment !== 'development') fail('ENVIRONMENT_REQUIRED');
  let ref;
  if (environment === 'production') {
    if (typeof projectRef !== 'string' || projectRef.length === 0) fail('PROJECT_REF_REQUIRED');
    if (projectRef === developmentProjectRef) fail('DEVELOPMENT_PROJECT_REFUSED');
    if (!/^[a-z]{20}$/.test(projectRef)) fail('PROJECT_REF_INVALID');
    ref = projectRef;
  } else {
    if (projectRef !== undefined && projectRef !== developmentProjectRef) fail('DEVELOPMENT_PROJECT_REQUIRED');
    ref = developmentProjectRef;
  }
  if (config === null || typeof config !== 'object') fail('CONFIGURATION_REQUIRED');
  const url = config.SUPABASE_URL;
  const key = config.SUPABASE_PUBLISHABLE_KEY;
  if (typeof url !== 'string' || url.length === 0) fail('SUPABASE_URL_REQUIRED');
  if (typeof key !== 'string' || key.length === 0) fail('PUBLIC_CLIENT_KEY_REQUIRED');
  if (!url.startsWith('https://')) fail('HTTPS_REQUIRED');
  if (environment === 'production' && url.includes(developmentProjectRef)) fail('DEVELOPMENT_PROJECT_REFUSED');
  if (url !== `https://${ref}.supabase.co`) fail('PROJECT_URL_MISMATCH');
  if (key.length > 8192 || key !== key.trim()) fail('PUBLIC_CLIENT_KEY_REQUIRED');
  if (key.startsWith('sb_secret_')) fail('SECRET_KEY_REFUSED');
  if (key.startsWith('sb_publishable_')) {
    if (!/^sb_publishable_[A-Za-z0-9_-]{8,}$/.test(key)) fail('PUBLIC_CLIENT_KEY_REQUIRED');
    // A publishable key does not name its project; the development project's
    // known key is still refused for production.
    if (environment === 'production' && key === developmentPublishableKey) fail('DEVELOPMENT_PROJECT_REFUSED');
  } else {
    const claims = keyClaims(key);
    if (claims === null) fail('PUBLIC_CLIENT_KEY_REQUIRED');
    if (claims.role === 'service_role') fail('SECRET_KEY_REFUSED');
    if (claims.role !== 'anon') fail('PUBLIC_CLIENT_KEY_REQUIRED');
    if (claims.ref !== ref) fail('PROJECT_KEY_MISMATCH');
  }
  return ref;
}

async function readDevelopmentPublishableKey() {
  try {
    const defines = JSON.parse((await readFile(developmentDefinesPath, 'utf8')).replace(/^﻿/, ''));
    return typeof defines.SUPABASE_PUBLISHABLE_KEY === 'string' ? defines.SUPABASE_PUBLISHABLE_KEY : undefined;
  } catch {
    return undefined;
  }
}

export async function main(argv = process.argv.slice(2), cwd = process.cwd()) {
  const { values, positionals } = parseArgs({
    args: argv,
    options: {
      environment: { type: 'string' },
      'project-ref': { type: 'string' },
      input: { type: 'string' },
    },
    allowPositionals: true,
    strict: true,
  });
  if (positionals.length > 1 || (values.input !== undefined && positionals.length > 0)) fail('ONE_INPUT_FILE_ONLY');
  const environment = values.environment;
  if (environment !== 'production' && environment !== 'development') fail('ENVIRONMENT_REQUIRED');
  const named = values.input ?? positionals[0];
  // Production reads only the file the caller names; development keeps the
  // existing private local default.
  if (environment === 'production' && named === undefined) fail('INPUT_FILE_REQUIRED');
  const input = path.resolve(cwd, named ?? '.env.production.json');
  let config;
  try {
    config = JSON.parse((await readFile(input, 'utf8')).replace(/^﻿/, ''));
  } catch {
    fail('CONFIGURATION_UNREADABLE');
  }
  const ref = validatePublicClient({
    environment,
    projectRef: values['project-ref'],
    config,
    developmentPublishableKey: environment === 'production' ? await readDevelopmentPublishableKey() : undefined,
  });
  const output = path.resolve(cwd, 'build/sales-release/public-client.json');
  await mkdir(path.dirname(output), { recursive: true });
  await writeFile(
    output,
    JSON.stringify({ SUPABASE_URL: config.SUPABASE_URL, SUPABASE_PUBLISHABLE_KEY: config.SUPABASE_PUBLISHABLE_KEY }, null, 2) +
      '\n',
  );
  console.log(
    `Prepared allowlisted ${environment} public client configuration for ${ref}. No server or signing credentials copied.`,
  );
  return { environment, ref, output };
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    await main();
  } catch (error) {
    console.error(error instanceof Error ? error.message : 'PREPARE_CONFIG_FAILED');
    process.exitCode = 1;
  }
}
