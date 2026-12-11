// Backup and restore rehearsal on a local Supabase stack (Phase 6).
//
//   supabase start                      (this checkout, on the release commit)
//   node tools/release-rehearsal/migration-rehearsal.mjs --local-stack --candidates-file <approved.txt>
//   node tools/release-rehearsal/backup-restore-local.mjs [--keep] [--report <file>]
//
// 1. Adds a synthetic fixture to the running local stack: two organizations,
//    each owned by its own user, and private objects in every Jentra private
//    bucket that exists (enrollment photos, HR documents, project expense
//    evidence, assurance evidence, organization archives).
// 2. Fingerprints the source: row counts, RLS flags, policies, function
//    grants, migration ledger, what each fixture user can see through RLS,
//    and the SHA-256 of every fixture object.
// 3. Dumps roles, schema, data and the migration ledger with `supabase db dump --local`.
// 4. Starts a second, empty stack (project id Jentra_OS_restore, ports +1000)
//    in build/release-rehearsal/restore-stack, restores the dump into it with
//    psql, and copies the object bytes through the Storage API.
// 5. Fingerprints the restored stack and fails on any difference.
//
// Only 127.0.0.1 is ever contacted. Dumps hold password hashes, so they stay in
// build/ (ignored by git) and are deleted at the end unless --keep is given.
// Needs Docker, the Supabase CLI and psql on PATH.
import { spawnSync } from "node:child_process";
import { createHash, randomUUID } from "node:crypto";
import { mkdir, readFile, rm, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { compareFingerprints, FINGERPRINT_QUERY, FINGERPRINT_SETUP, rlsProbeSql, summarize } from "./fingerprint.mjs";

const root = fileURLToPath(new URL("../../", import.meta.url));
export const PORT_OFFSET = 1000;
export const RESTORE_PROJECT_ID = "Jentra_OS_restore";

// Private buckets created by the tracked migrations and candidates.
export const privateBuckets = [
  "jentra-enrollment-photos", "jentra-hr-private", "jentra-project-expense-private",
  "jentra-assurance-evidence", "jentra-organization-archives",
];

// Organization data each fixture user can see. Each user must see exactly
// their own organization, before and after the restore.
export const probeTables = ["core.tenants", "core.memberships", "core.role_assignments",
  "core.legal_entities", "core.branches"];

export const fixtureUsers = [
  { id: "6a0d1f0e-5c1a-4f57-9a43-0d6e1b2f0a01", email: "rehearsal-a@example.invalid", slug: "rehearsal-org-a", name: "Rehearsal Org A" },
  { id: "6a0d1f0e-5c1a-4f57-9a43-0d6e1b2f0a02", email: "rehearsal-b@example.invalid", slug: "rehearsal-org-b", name: "Rehearsal Org B" },
];

export function isLocalUrl(url) {
  try { return ["127.0.0.1", "localhost"].includes(new URL(url).hostname); } catch { return false; }
}

// The restore stack's config: same settings, its own project id and ports, so
// both stacks run side by side. Edge functions are not needed for a restore.
export function restoreConfig(toml, offset = PORT_OFFSET) {
  let section = "";
  const lines = [];
  for (const line of toml.split(/\r?\n/)) {
    const header = /^\s*\[([^\]]+)\]/.exec(line);
    if (header) section = header[1];
    if (section.startsWith("functions.")) continue;
    if (/^\s*project_id\s*=/.test(line)) { lines.push(`project_id = "${RESTORE_PROJECT_ID}"`); continue; }
    let next = line.replace(/^(\s*(?:port|shadow_port|inspector_port)\s*=\s*)(\d+)/, (_, key, port) => key + (Number(port) + offset));
    if (section === "db.seed") next = next.replace(/^(\s*enabled\s*=\s*)true/, "$1false");
    lines.push(next);
  }
  return lines.join("\n");
}

// SQL for the fixture organizations. Idempotent: an existing slug is kept.
export function fixtureSql(users = fixtureUsers) {
  const statements = [`do $$ begin
    if to_regclass('billing.subscription_checkout_settings') is not null then
      update billing.subscription_checkout_settings set enforce_checkout = false;
    end if;
  end $$;`];
  for (const user of users) {
    statements.push(`insert into auth.users (id, email, email_confirmed_at, raw_app_meta_data, raw_user_meta_data, created_at)
  values ('${user.id}', '${user.email}', now(), '{"provider":"email"}', '{}', now()) on conflict (id) do nothing;`);
    statements.push(`begin;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"${user.id}","email":"${user.email}","role":"authenticated","aal":"aal2"}';
select case when exists (select 1 from core.tenants where slug = '${user.slug}') then null
  else api.bootstrap_tenant('${user.name}', '${user.slug}', '${user.name}', 'MAIN', 'Head office', 'HQ') end;
commit;`);
  }
  return statements.join("\n");
}

// A small object of the bucket's first allowed type.
export function fixtureObject(bucket, allowedMimeTypes, runId) {
  const type = allowedMimeTypes?.[0] ?? "application/pdf";
  const marker = `jentra backup rehearsal ${runId} ${bucket}`;
  let bytes, ext;
  if (type === "image/jpeg") {
    bytes = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.from(marker), Buffer.from([0xff, 0xd9])]);
    ext = "jpg";
  } else if (type === "application/pdf") {
    bytes = Buffer.from(`%PDF-1.4\n% ${marker}\n%%EOF\n`);
    ext = "pdf";
  } else {
    bytes = Buffer.from(marker + "\n");
    ext = "bin";
  }
  return { type, bytes, path: `rehearsal/${runId}/${randomUUID()}.${ext}` };
}

export const sha256 = bytes => createHash("sha256").update(bytes).digest("hex");

// Differences between two object manifests ({"bucket/path": sha256}).
export function compareManifests(before, after) {
  const differences = [];
  for (const [key, digest] of Object.entries(before)) {
    if (!(key in after)) differences.push(`${key}: missing after restore`);
    else if (after[key] !== digest) differences.push(`${key}: content differs`);
  }
  for (const key of Object.keys(after)) if (!(key in before)) differences.push(`${key}: only after restore`);
  return differences;
}

function run(command, args, { input, cwd = root, capture = false } = {}) {
  const result = spawnSync(command, args, { cwd, input, encoding: "utf8", windowsHide: true,
    stdio: capture || input !== undefined ? "pipe" : "inherit", shell: process.platform === "win32" && command === "supabase" });
  if (result.error) throw new Error(`${command} is required: ${result.error.message}`);
  if (result.status !== 0) throw new Error(`${command} ${args.join(" ")} failed: ${(result.stderr || "").trim()}`);
  return result.stdout ?? "";
}

function psql(url, sql) {
  if (!isLocalUrl(url.replace(/^postgres(ql)?:/, "http:"))) throw new Error("Refusing a non-local database: " + url);
  return run("psql", [url, "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-f", "-"], { input: sql });
}

function stackStatus(workdir) {
  const status = JSON.parse(run("supabase", ["status", "-o", "json", "--workdir", workdir], { capture: true }));
  const stack = { api: status.API_URL, db: status.DB_URL, key: status.SERVICE_ROLE_KEY ?? status.SECRET_KEY };
  if (!stack.api || !stack.db || !stack.key) throw new Error("supabase status gave no API URL, DB URL or service key.");
  if (!isLocalUrl(stack.api) || !isLocalUrl(stack.db.replace(/^postgres(ql)?:/, "http:"))) {
    throw new Error("Refusing a stack that is not on 127.0.0.1: " + stack.api);
  }
  return stack;
}

async function storage(stack, method, bucket, path, body, type) {
  const url = `${stack.api}/storage/v1/object/${method === "GET" ? "authenticated/" : ""}${bucket}/${path}`;
  const response = await fetch(url, { method, body, headers: { authorization: `Bearer ${stack.key}`, apikey: stack.key,
    ...(type ? { "content-type": type, "x-upsert": "true" } : {}) } });
  if (!response.ok) throw new Error(`Storage ${method} ${bucket}/${path}: ${response.status} ${await response.text()}`);
  return method === "GET" ? Buffer.from(await response.arrayBuffer()) : null;
}

function fingerprintOf(stack) {
  const [line, ...probe] = psql(stack.db, [FINGERPRINT_SETUP, FINGERPRINT_QUERY,
    rlsProbeSql(fixtureUsers.map(user => user.id), probeTables)].join("\n")).trim().split("\n");
  const ledger = psql(stack.db, "select coalesce(string_agg(version || '_' || coalesce(name, ''), ',' order by version), '') from supabase_migrations.schema_migrations;").trim();
  return { fingerprint: JSON.parse(line), probe: probe.map(row => JSON.parse(row)), ledger: ledger ? ledger.split(",") : [] };
}

async function manifestOf(stack, objects) {
  const manifest = {};
  for (const { bucket, path } of objects) manifest[`${bucket}/${path}`] = sha256(await storage(stack, "GET", bucket, path));
  return manifest;
}

// Each fixture user must see exactly one organization: their own.
export function probeProblems(probe) {
  return probe.filter(row => Number(row["core.tenants"]) !== 1).map(row => `${row.user} sees ${row["core.tenants"]} organizations`);
}

export async function rehearseBackupRestore({ keep = false } = {}) {
  const runId = new Date().toISOString().replace(/[:.]/g, "-");
  const work = join(root, "build", "release-rehearsal");
  const dumps = join(work, "dump-" + runId);
  const restoreDir = join(work, "restore-stack");
  await mkdir(dumps, { recursive: true });

  const source = stackStatus(root);
  psql(source.db, fixtureSql());
  const buckets = JSON.parse(psql(source.db, `select coalesce(json_agg(json_build_object('id', id, 'mime', allowed_mime_types)), '[]')
    from storage.buckets where id in (${privateBuckets.map(b => `'${b}'`).join(",")}) and not public;`));
  const objects = [];
  for (const bucket of buckets) {
    for (let i = 0; i < 2; i++) {
      const object = fixtureObject(bucket.id, bucket.mime, runId);
      await storage(source, "POST", bucket.id, object.path, object.bytes, object.type);
      objects.push({ bucket: bucket.id, path: object.path, type: object.type });
    }
  }
  if (!objects.length) throw new Error("No Jentra private bucket exists on the local stack.");
  const before = { ...fingerprintOf(source), manifest: await manifestOf(source, objects) };

  const file = name => join(dumps, name);
  run("supabase", ["db", "dump", "--local", "--role-only", "-f", file("roles.sql")]);
  run("supabase", ["db", "dump", "--local", "-f", file("schema.sql")]);
  run("supabase", ["db", "dump", "--local", "--data-only", "--use-copy", "-f", file("data.sql")]);
  run("supabase", ["db", "dump", "--local", "--data-only", "--use-copy", "-s", "supabase_migrations", "-f", file("ledger.sql")]);

  await rm(restoreDir, { recursive: true, force: true });
  await mkdir(join(restoreDir, "supabase", "migrations"), { recursive: true });
  const config = await readFile(join(root, "supabase", "config.toml"), "utf8");
  await writeFile(join(restoreDir, "supabase", "config.toml"), restoreConfig(config));
  run("supabase", ["start", "--workdir", restoreDir, "-x", "studio,edge-runtime,logflare,vector,realtime"]);
  try {
    const target = stackStatus(restoreDir);
    // The documented Supabase restore: roles, schema, then data with triggers off.
    run("psql", [target.db, "-X", "-q", "--single-transaction", "-v", "ON_ERROR_STOP=1",
      "-f", file("roles.sql"), "-f", file("schema.sql"),
      "-c", "set session_replication_role = replica", "-f", file("data.sql")]);
    psql(target.db, "create schema if not exists supabase_migrations;\n" +
      "create table if not exists supabase_migrations.schema_migrations (version text primary key, statements text[], name text);\n" +
      "truncate supabase_migrations.schema_migrations;\n" + await readFile(file("ledger.sql"), "utf8"));
    for (const object of objects) {
      await storage(target, "POST", object.bucket, object.path, await storage(source, "GET", object.bucket, object.path), object.type);
    }
    const after = { ...fingerprintOf(target), manifest: await manifestOf(target, objects) };
    const differences = [
      ...compareFingerprints(before.fingerprint, after.fingerprint),
      ...compareManifests(before.manifest, after.manifest),
      ...(JSON.stringify(before.probe) === JSON.stringify(after.probe) ? [] : ["RLS probe results differ"]),
      ...(before.ledger.join() === after.ledger.join() ? [] : [`migration ledger: ${before.ledger.length} -> ${after.ledger.length} rows`]),
      ...probeProblems(after.probe),
    ];
    return {
      kind: "backup-restore-rehearsal", mode: "local supabase stacks (127.0.0.1)", ranAt: new Date().toISOString(),
      commit: run("git", ["rev-parse", "HEAD"], { capture: true }).trim(),
      buckets: buckets.map(b => b.id), objects: objects.length, ledgerRows: before.ledger.length,
      schema: summarize(before.fingerprint), probe: { tables: probeTables, before: before.probe, after: after.probe },
      differences, ok: differences.length === 0,
    };
  } finally {
    if (!keep) {
      run("supabase", ["stop", "--no-backup", "--workdir", restoreDir]);
      await rm(dumps, { recursive: true, force: true });
    }
  }
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const args = process.argv.slice(2);
  const unknown = args.filter((arg, i) => !["--keep", "--report"].includes(arg) && args[i - 1] !== "--report");
  if (unknown.length) throw new Error("Unknown option " + unknown[0]);
  const reportFile = args.includes("--report") ? args[args.indexOf("--report") + 1]
    : "build/release-rehearsal/backup-restore-report.json";
  const report = await rehearseBackupRestore({ keep: args.includes("--keep") });
  await mkdir(dirname(resolve(reportFile)), { recursive: true });
  await writeFile(reportFile, JSON.stringify(report, null, 2) + "\n");
  console.log(`${report.ok ? "PASS" : "FAIL"}: ${report.objects} objects in ${report.buckets.length} buckets, ` +
    `${report.differences.length} differences. Report: ${reportFile}`);
  process.exitCode = report.ok ? 0 : 1;
}
