import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { developmentProjectRef } from '../sales-release/prepare-config.mjs';

export { developmentProjectRef };

// The Hosting templates name no project. Staging writes the deployable
// firebase.json for one explicitly chosen environment and project ref.
export const projectRefPlaceholder = '__SUPABASE_PROJECT_REF__';
const toolsDirectory = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
export const hostingTemplates = Object.freeze({
  sales: path.join(toolsDirectory, 'sales-web', 'firebase.template.json'),
  employee: path.join(toolsDirectory, 'employee-web', 'firebase.template.json'),
});

function fail(code) {
  // Codes only, as in the release scripts.
  throw new Error(code);
}

/** Returns the project ref for one explicit environment, or throws a code. */
export function resolveProjectRef({ environment, projectRef } = {}) {
  if (environment === 'development') {
    if (projectRef !== undefined && projectRef !== developmentProjectRef) fail('DEVELOPMENT_PROJECT_REQUIRED');
    return developmentProjectRef;
  }
  if (environment !== 'production') fail('ENVIRONMENT_REQUIRED');
  if (typeof projectRef !== 'string' || projectRef.length === 0) fail('PROJECT_REF_REQUIRED');
  if (projectRef === developmentProjectRef) fail('DEVELOPMENT_PROJECT_REFUSED');
  if (!/^[a-z]{20}$/.test(projectRef)) fail('PROJECT_REF_INVALID');
  return projectRef;
}

export const supabaseOrigin = ref => `https://${ref}.supabase.co`;
const realtimeOrigin = ref => `wss://${ref}.supabase.co`;

function connectSources(config) {
  const policies = [];
  for (const rule of config?.hosting?.headers ?? []) {
    for (const header of rule.headers ?? []) {
      if (header.key === 'Content-Security-Policy') policies.push(header.value);
    }
  }
  if (policies.length !== 1) fail('HOSTING_TEMPLATE_INVALID');
  const directive = policies[0]
    .split(';')
    .map(part => part.trim())
    .find(part => part.startsWith('connect-src '));
  if (directive === undefined) fail('HOSTING_TEMPLATE_INVALID');
  return directive.split(/\s+/).slice(1);
}

/**
 * Renders a Hosting template for one environment. Only the CSP connect-src
 * names the project, as exactly its HTTPS and realtime origins; everything
 * else is the template's bytes unchanged.
 */
export function renderHostingConfig(template, target) {
  const ref = resolveProjectRef(target);
  if (template.split(projectRefPlaceholder).length !== 3) fail('HOSTING_TEMPLATE_INVALID');
  if (/[a-z0-9-]+\.supabase\.co/i.test(template.replaceAll(`${projectRefPlaceholder}.supabase.co`, ''))) {
    fail('HOSTING_TEMPLATE_INVALID');
  }
  const rendered = template.replaceAll(projectRefPlaceholder, ref);
  let config;
  try {
    config = JSON.parse(rendered);
  } catch {
    fail('HOSTING_TEMPLATE_INVALID');
  }
  const expected = ["'self'", supabaseOrigin(ref), realtimeOrigin(ref)];
  const actual = connectSources(config);
  if (actual.length !== expected.length || actual.some((source, index) => source !== expected[index])) {
    fail('HOSTING_TEMPLATE_INVALID');
  }
  // Glob paths in Hosting rules may use '*'; a host never may.
  if (/\*[^"\s;]*\.supabase\.co|(?:https?|wss?):\/\/\*/i.test(rendered)) fail('WILDCARD_ORIGIN_REFUSED');
  return rendered;
}

/** Reads the named app's template and renders it for one environment. */
export async function renderHostingFile(app, target) {
  const templatePath = hostingTemplates[app];
  if (templatePath === undefined) fail('HOSTING_APP_UNKNOWN');
  return renderHostingConfig(await readFile(templatePath, 'utf8'), target);
}
