import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import {
  developmentProjectRef,
  hostingTemplates,
  projectRefPlaceholder,
  renderHostingConfig,
  renderHostingFile,
  resolveProjectRef,
} from './hosting-config.mjs';

// SHA-256 of tools/sales-web/firebase.json and tools/employee-web/firebase.json
// as committed (LF) before they became templates. Development must not change.
const previousDevelopmentSha256 = {
  sales: '44c7a732d0641b6374cf532162e793ee613b40ee87829e6d70f3a7fa1b13dcac',
  employee: '9b9a073fb1a4fd4cb3ee88ec3bc13d33bd54f4297f7f0f0ba7cf07b5fed6a836',
};
const productionRef = 'abcdefghijklmnopqrst';
const development = { environment: 'development' };
const production = { environment: 'production', projectRef: productionRef };
const lf = text => text.replaceAll('\r\n', '\n');
const sha256 = text => createHash('sha256').update(text).digest('hex');
const headersOf = rendered =>
  Object.fromEntries(JSON.parse(rendered).hosting.headers[0].headers.map(header => [header.key, header.value]));

for (const app of Object.keys(hostingTemplates)) {
  test(`${app}: development output is byte-equal to the previous firebase.json`, async () => {
    const template = await readFile(hostingTemplates[app], 'utf8');
    for (const target of [development, { environment: 'development', projectRef: developmentProjectRef }]) {
      const rendered = await renderHostingFile(app, target);
      assert.equal(sha256(lf(rendered)), previousDevelopmentSha256[app]);
      assert.equal(rendered.includes('\r\n'), template.includes('\r\n'));
    }
  });

  test(`${app}: production output names only the production project`, async () => {
    const template = await readFile(hostingTemplates[app], 'utf8');
    const rendered = await renderHostingFile(app, production);
    assert.equal(rendered.includes(developmentProjectRef), false);
    assert.equal(rendered.includes(projectRefPlaceholder), false);
    assert.deepEqual(
      [...rendered.matchAll(/[a-z0-9*-]+\.supabase\.co/gi)].map(match => match[0]),
      [`${productionRef}.supabase.co`, `${productionRef}.supabase.co`],
    );
    assert.match(
      headersOf(rendered)['Content-Security-Policy'],
      new RegExp(`connect-src 'self' https://${productionRef}\\.supabase\\.co wss://${productionRef}\\.supabase\\.co;`),
    );
    // Every other byte is the template's: same headers, rewrites and site.
    assert.equal(rendered, template.replaceAll(projectRefPlaceholder, productionRef));
    assert.deepEqual(
      { ...headersOf(rendered), 'Content-Security-Policy': undefined },
      { ...headersOf(await renderHostingFile(app, development)), 'Content-Security-Policy': undefined },
    );
  });

  test(`${app}: no output contains a wildcard origin`, async () => {
    for (const target of [development, production]) {
      const rendered = await renderHostingFile(app, target);
      assert.doesNotMatch(rendered, /\*\.supabase\.co|(?:https?|wss?):\/\/\*/i);
    }
  });
}

test('refuses a missing or unknown environment', () => {
  for (const target of [undefined, {}, { environment: 'staging' }, { projectRef: productionRef }]) {
    assert.throws(() => resolveProjectRef(target), /^Error: ENVIRONMENT_REQUIRED$/);
  }
});

test('production refuses a missing project ref', async () => {
  for (const projectRef of [undefined, '']) {
    await assert.rejects(renderHostingFile('sales', { environment: 'production', projectRef }), /^Error: PROJECT_REF_REQUIRED$/);
    await assert.rejects(renderHostingFile('employee', { environment: 'production', projectRef }), /^Error: PROJECT_REF_REQUIRED$/);
  }
});

test('production refuses the development project ref', async () => {
  for (const app of Object.keys(hostingTemplates)) {
    await assert.rejects(
      renderHostingFile(app, { environment: 'production', projectRef: developmentProjectRef }),
      /^Error: DEVELOPMENT_PROJECT_REFUSED$/,
    );
  }
});

test('production refuses a malformed or wildcard ref', () => {
  for (const projectRef of ['*', '*.supabase.co', 'ABCDEFGHIJKLMNOPQRST', 'abc', `${productionRef}x`, 'abcdefghij.klmnopqrs']) {
    assert.throws(() => resolveProjectRef({ environment: 'production', projectRef }), /^Error: PROJECT_REF_INVALID$/);
  }
});

test('development refuses any other project ref', () => {
  assert.throws(() => resolveProjectRef({ environment: 'development', projectRef: productionRef }), /^Error: DEVELOPMENT_PROJECT_REQUIRED$/);
});

test('refuses a template with a wildcard, a fixed project or a changed connect-src', async () => {
  const template = await readFile(hostingTemplates.sales, 'utf8');
  for (const altered of [
    template.replace("img-src 'self'", "img-src 'self' https://*.supabase.co"),
    template.replace("img-src 'self'", `img-src 'self' https://${developmentProjectRef}.supabase.co`),
    template.replace("connect-src 'self'", "connect-src 'self' https://example.com"),
    template.replace(`wss://${projectRefPlaceholder}.supabase.co`, ''),
  ]) {
    assert.throws(() => renderHostingConfig(altered, production), /^Error: (HOSTING_TEMPLATE_INVALID|WILDCARD_ORIGIN_REFUSED)$/);
  }
});
