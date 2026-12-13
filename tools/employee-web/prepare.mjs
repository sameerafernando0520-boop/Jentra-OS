import { createHash } from 'node:crypto';
import { copyFile, mkdir, open, readFile, readdir, realpath, writeFile } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseArgs } from 'node:util';
import { renderHostingFile, resolveProjectRef, supabaseOrigin } from '../web-hosting/hosting-config.mjs';

const toolDirectory = path.dirname(fileURLToPath(import.meta.url));
const maximumPublicBytes = 128 * 1024 * 1024;
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const forbiddenName = /(^|\/)(\.[^/]+|node_modules)(\/|$)|firebase-adminsdk|service[-_]?account|google-services\.json|\.(?:map|pem|pfx|p12|key|env)$/i;
export const reviewedApplicationLoad = `_flutter.loader.load({
  config: {
    canvasKitBaseUrl: 'canvaskit/',
    forceSingleThreadedSkwasm: true,
  },
});`;

export function assertPublicContent(bytes, relativeName) {
  if (forbiddenName.test(relativeName)) throw new Error(`Private or debug file rejected: ${relativeName}`);
  if (!/\.(?:html|m?js|json|css|txt)$/i.test(relativeName)) return;
  const text = bytes.toString('utf8');
  if (/-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|sb_secret_[A-Za-z0-9_-]{8,}/.test(text)) {
    throw new Error(`Secret material rejected in public artifact: ${relativeName}`);
  }
  for (const match of text.matchAll(/eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+/g)) {
    try {
      if (JSON.parse(Buffer.from(match[0].split('.')[1], 'base64url').toString()).role === 'service_role') {
        throw new Error(`Privileged server credential rejected in public artifact: ${relativeName}`);
      }
    } catch (error) {
      if (error.message.startsWith('Privileged server credential')) throw error;
    }
  }
}

async function readPublicFile(filePath, relativeName) {
  const file = await open(filePath, 'r');
  try {
    // Reject large files before allocation, and also bound a file that grows
    // after the metadata check. A public build directory is mutable input.
    if ((await file.stat()).size > maximumPublicBytes) {
      throw new Error(`Oversized public artifact: ${relativeName}`);
    }
    const chunks = [];
    let length = 0;
    for await (const chunk of file.createReadStream({ autoClose: false, highWaterMark: 64 * 1024 })) {
      length += chunk.length;
      if (length > maximumPublicBytes) throw new Error(`Oversized public artifact: ${relativeName}`);
      chunks.push(chunk);
    }
    return Buffer.concat(chunks, length);
  } finally {
    await file.close();
  }
}

// allowedOrigin is the selected project's origin: https://<ref>.supabase.co.
export async function inspectBuild(buildDirectory, allowedOrigin) {
  if (typeof allowedOrigin !== 'string' || !/^https:\/\/[a-z]{20}\.supabase\.co$/.test(allowedOrigin)) {
    throw new Error('The approved Supabase public origin must be named.');
  }
  const root = await realpath(buildDirectory);
  const files = [];
  async function visit(directory, prefix = '') {
    for (const entry of await readdir(directory, { withFileTypes: true })) {
      const name = `${prefix}${entry.name}`;
      // Flutter records its local build identity here. This exact root file
      // is metadata, not a served app asset; other hidden files still fail.
      if (name === '.last_build_id' && entry.isFile()) continue;
      if (entry.isSymbolicLink()) throw new Error(`Symlink rejected in public artifact: ${name}`);
      if (entry.isDirectory()) {
        if (forbiddenName.test(`${name}/`)) throw new Error(`Private directory rejected: ${name}`);
        await visit(path.join(directory, entry.name), `${name}/`);
      } else if (entry.isFile()) {
        const bytes = await readPublicFile(path.join(directory, entry.name), name);
        assertPublicContent(bytes, name);
        files.push({ path: name, bytes: bytes.length, sha256: digest(bytes) });
      } else {
        throw new Error(`Unsupported filesystem entry: ${name}`);
      }
    }
  }
  await visit(root);
  files.sort((a, b) => a.path.localeCompare(b.path));
  const names = new Set(files.map(file => file.path));
  for (const required of ['index.html', 'main.dart.js', 'flutter_bootstrap.js', 'manifest.json', '404.html', 'canvaskit/canvaskit.js', 'canvaskit/canvaskit.wasm']) {
    if (!names.has(required)) throw new Error(`Incomplete Flutter web build: ${required}`);
  }
  const bootstrap = (await readPublicFile(path.join(root, 'flutter_bootstrap.js'), 'flutter_bootstrap.js')).toString('utf8');
  // The bundled Flutter SDK itself defines serviceWorkerSettings. Only the
  // reviewed, final application call determines whether one is configured.
  const applicationLoads = [...bootstrap.matchAll(/_flutter\.loader\.load\s*\(/g)];
  if (bootstrap.includes('{{') || applicationLoads.length !== 1 ||
      !bootstrap.replaceAll('\r\n', '\n').trimEnd().endsWith(reviewedApplicationLoad)) {
    throw new Error('Build must use the reviewed local-engine, noncaching bootstrap.');
  }
  const index = (await readPublicFile(path.join(root, 'index.html'), 'index.html')).toString('utf8');
  if (index.includes('$FLUTTER_BASE_HREF') || !/<base href="\/">/.test(index)) {
    throw new Error('Build must target the Hosting origin root.');
  }
  const program = (await readPublicFile(path.join(root, 'main.dart.js'), 'main.dart.js')).toString('utf8');
  if (!program.includes(allowedOrigin)) throw new Error('Compiled app is missing the approved Supabase public origin.');
  const foreignOrigins = [...program.matchAll(/https:\/\/[a-z0-9-]+\.supabase\.co/gi)].map(match => match[0]).filter(origin => origin !== allowedOrigin);
  if (foreignOrigins.length) throw new Error('Compiled app contains a different Supabase project origin.');
  return { root, files, buildSha256: digest(JSON.stringify(files)) };
}

// target is { environment: 'development' | 'production', projectRef }. Production
// needs the production ref named; there is no default project.
export async function stageBuild(buildDirectory, target, outputParent = path.join(toolDirectory, '.staging')) {
  const projectRef = resolveProjectRef(target);
  const allowedOrigin = supabaseOrigin(projectRef);
  const hostingConfig = await renderHostingFile('employee', target);
  const inspected = await inspectBuild(buildDirectory, allowedOrigin);
  const releaseDirectory = path.resolve(outputParent, `${new Date().toISOString().replace(/[:.]/g, '-')}-${inspected.buildSha256.slice(0, 12)}`);
  const publicDirectory = path.join(releaseDirectory, 'public');
  // Fresh immutable staging avoids stale assets and never recursively clears an
  // existing installation, checkout or previous preview package.
  await mkdir(releaseDirectory, { recursive: false });
  await mkdir(publicDirectory);
  for (const file of inspected.files) {
    const destination = path.join(publicDirectory, ...file.path.split('/'));
    await mkdir(path.dirname(destination), { recursive: true });
    await copyFile(path.join(inspected.root, ...file.path.split('/')), destination);
    if (digest(await readPublicFile(destination, file.path)) !== file.sha256) throw new Error('Build changed while being staged.');
  }
  await writeFile(path.join(releaseDirectory, 'firebase.json'), hostingConfig, { flag: 'wx' });
  const manifest = {
    schema: 2,
    site: 'jentra-os',
    project: 'jentra-os',
    deployment: 'preview-only',
    environment: target.environment,
    supabaseProjectRef: projectRef,
    supabaseOrigin: allowedOrigin,
    createdAt: new Date().toISOString(),
    buildSha256: inspected.buildSha256,
    hostingConfigSha256: digest(await readFile(path.join(releaseDirectory, 'firebase.json'))),
    files: inspected.files,
  };
  await writeFile(path.join(releaseDirectory, 'release-manifest.json'), `${JSON.stringify(manifest, null, 2)}\n`, { flag: 'wx' });
  return { releaseDirectory, environment: target.environment, projectRef, buildSha256: inspected.buildSha256, files: inspected.files.length };
}

export async function verifyStage(releaseDirectory) {
  const manifest = JSON.parse(await readFile(path.join(releaseDirectory, 'release-manifest.json'), 'utf8'));
  const target = { environment: manifest.environment, projectRef: manifest.supabaseProjectRef };
  let projectRef;
  try {
    projectRef = resolveProjectRef(target);
  } catch {
    throw new Error('Preview package identity does not match this deployment tool.');
  }
  const allowedOrigin = supabaseOrigin(projectRef);
  if (manifest.schema !== 2 || manifest.site !== 'jentra-os' || manifest.project !== 'jentra-os' || manifest.deployment !== 'preview-only' ||
      manifest.supabaseProjectRef !== projectRef || manifest.supabaseOrigin !== allowedOrigin) {
    throw new Error('Preview package identity does not match this deployment tool.');
  }
  const inspected = await inspectBuild(path.join(releaseDirectory, 'public'), allowedOrigin);
  if (inspected.buildSha256 !== manifest.buildSha256 || JSON.stringify(inspected.files) !== JSON.stringify(manifest.files)) {
    throw new Error('Preview package files differ from the reviewed manifest.');
  }
  const actualConfig = await readFile(path.join(releaseDirectory, 'firebase.json'));
  const reviewedConfig = Buffer.from(await renderHostingFile('employee', target));
  if (digest(actualConfig) !== manifest.hostingConfigSha256 || !actualConfig.equals(reviewedConfig)) {
    throw new Error('Preview Hosting configuration differs from the reviewed configuration.');
  }
  return { environment: manifest.environment, projectRef, buildSha256: inspected.buildSha256, files: inspected.files.length };
}

const usage = 'Usage: node tools/employee-web/prepare.mjs stage <Flutter-build-directory> --environment development|production [--project-ref <ref>] | verify <release-directory>';

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    let parsed;
    try {
      parsed = parseArgs({
        allowPositionals: true,
        options: { environment: { type: 'string' }, 'project-ref': { type: 'string' } },
      });
    } catch {
      throw new Error(usage);
    }
    const { values, positionals } = parsed;
    const [mode, directory] = positionals;
    if (!['stage', 'verify'].includes(mode) || !directory || positionals.length !== 2 ||
        (mode === 'verify' && Object.keys(values).length > 0)) {
      throw new Error(usage);
    }
    if (mode === 'stage') {
      const target = { environment: values.environment, projectRef: values['project-ref'] };
      resolveProjectRef(target);
      await mkdir(path.join(toolDirectory, '.staging'), { recursive: true });
      console.log(JSON.stringify(await stageBuild(directory, target)));
    } else {
      console.log(JSON.stringify(await verifyStage(directory)));
    }
  } catch (error) {
    console.error(error.message);
    process.exitCode = 1;
  }
}
