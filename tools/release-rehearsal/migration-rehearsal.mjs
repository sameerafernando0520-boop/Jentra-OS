// Migration rehearsal for the first production install (Phase 6).
//
// Applies every tracked migration and then the selected candidates to an empty
// database, records each one in a Supabase-style ledger, and checks that the
// ledger holds no unknown, missing, duplicate or out-of-order versions.
// Writes a short JSON report.
//
//   node tools/release-rehearsal/migration-rehearsal.mjs [options]
//     --candidates all-pending | none | <a.sql,b.sql>   default: all-pending
//     --candidates-file <file>   one candidate file name per line (# comments)
//     --ledger <file>            also compare a ledger export: JSON array of
//                                {version, name}, for example the result of
//                                select version, name from supabase_migrations.schema_migrations
//     --report <file>            default: build/release-rehearsal/migration-report.json
//     --local-stack              rehearse on the running local `supabase start`
//                                stack instead of PGlite (resets it first)
//
// The isolated mode needs no account, network or Docker. --local-stack runs
// `supabase db reset --local` and psql on 127.0.0.1 only; it never links to a
// hosted project.
import { spawnSync } from "node:child_process";
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { applySqlFiles, openIsolatedDatabase, pendingInstall } from "../../supabase/tests/isolated_database.mjs";
import { randomUUID } from "node:crypto";
import { FINGERPRINT_QUERY, FINGERPRINT_SETUP, rlsProbeSql, summarize } from "./fingerprint.mjs";

// Organization tables a signed-in user without a membership must not see.
const probeTables = ["core.tenants", "core.memberships", "core.role_assignments", "people.employees"];
const probeLeaks = probe => probe.flatMap(row => Object.entries(row)
  .filter(([key, value]) => key !== "user" && Number(value) > 0).map(([key]) => key));

const root = new URL("../../", import.meta.url);
const versioned = /^(\d{14})_(.+)\.sql$/;

// Needs pg_cron and pg_net, which PGlite lacks. Applied on a real stack.
export const isolatedSkips = new Map([
  ["20261009123000_wave5_supabase_schedule.sql", "needs pg_cron and pg_net (not in PGlite); applied by --local-stack"],
]);

export function parseVersioned(file) {
  const match = versioned.exec(file);
  if (!match) throw new Error("Not a versioned SQL file: " + file);
  return { version: match[1], name: match[2], file };
}

// Resolves the candidate selection against this checkout.
export function selectCandidates(spec, { pending, installed, allCandidates }) {
  if (spec === "none") return [];
  if (spec === "all-pending") return [...pending];
  const wanted = spec.map(name => name.trim()).filter(Boolean);
  const problems = [];
  for (const name of wanted) {
    if (installed.includes(name)) problems.push(name + " is already installed (copied into supabase/migrations)");
    else if (!allCandidates.includes(name)) problems.push(name + " is not a candidate in supabase/candidates");
  }
  if (new Set(wanted).size !== wanted.length) problems.push("a candidate is listed twice");
  if (problems.length) throw new Error("Candidate selection: " + problems.join("; "));
  return [...wanted].sort();
}

// The ledger the install should produce: tracked migrations in order, then the
// selected candidates in timestamp order.
export function expectedLedger(tracked, candidates) {
  return [
    ...tracked.map(file => ({ ...parseVersioned(file), source: "migration" })),
    ...candidates.map(file => ({ ...parseVersioned(file), source: "candidate" })),
  ];
}

// Checks a ledger against what the repository says it should be.
export function checkLedger(expected, actual) {
  const byVersion = new Map(expected.map(entry => [entry.version, entry]));
  const seen = new Map();
  const duplicates = [];
  for (const row of actual) {
    if (seen.has(row.version)) duplicates.push(row.version);
    seen.set(row.version, row);
  }
  const unknown = actual.filter(row => !byVersion.has(row.version) || byVersion.get(row.version).name !== row.name)
    .map(row => row.version + "_" + row.name);
  const missing = expected.filter(entry => !seen.has(entry.version)).map(entry => entry.file);
  const expectedVersions = expected.map(entry => entry.version);
  const duplicateFiles = expectedVersions.filter((version, i) => expectedVersions.indexOf(version) !== i);
  return { ok: !unknown.length && !missing.length && !duplicates.length && !duplicateFiles.length,
    unknown, missing, duplicateLedgerVersions: duplicates, duplicateFileVersions: [...new Set(duplicateFiles)] };
}

// Candidates whose own version is not after the newest tracked migration. The
// CLI refuses to push them in that position, so each one must be installed and
// copied into supabase/migrations under the version its install receives (as
// the 18 November install did).
export function needsNewVersion(tracked, candidates) {
  const newest = tracked.map(file => parseVersioned(file).version).sort().at(-1) ?? "";
  return candidates.filter(file => parseVersioned(file).version <= newest);
}

const LEDGER_SQL = `create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations
  (version text primary key, statements text[], name text);`;

async function rehearseIsolated(tracked, candidates) {
  const db = await openIsolatedDatabase();
  await db.exec(LEDGER_SQL);
  const applied = [];
  for (const [file, directory] of [
    ...tracked.map(file => [file, new URL("supabase/migrations/", root)]),
    ...candidates.map(file => [file, new URL("supabase/candidates/", root)]),
  ]) {
    await applySqlFiles(db, [[file, directory]]);
    const { version, name } = parseVersioned(file);
    await db.query("insert into supabase_migrations.schema_migrations(version, name) values ($1, $2)", [version, name]);
    applied.push(file);
  }
  const { rows: ledger } = await db.query("select version, name from supabase_migrations.schema_migrations order by version");
  await db.exec(FINGERPRINT_SETUP);
  const { rows: [{ fingerprint }] } = await db.query(FINGERPRINT_QUERY);
  // A signed-in user with no membership must see no organization data.
  const probe = (await db.exec(rlsProbeSql([randomUUID()], probeTables)))
    .flatMap(result => result.rows ?? []).map(row => row.probe);
  await db.close();
  return { applied, ledger, fingerprint, probe };
}

// Local stack: a psql that only ever reaches 127.0.0.1.
export const LOCAL_DB_URL = "postgresql://postgres:postgres@127.0.0.1:54322/postgres";

export function localPsql(sql, { url = LOCAL_DB_URL, run = spawnSync } = {}) {
  if (!/@(127\.0\.0\.1|localhost):/.test(url)) throw new Error("Refusing a non-local database: " + url);
  const result = run("psql", [url, "-X", "-q", "-At", "-v", "ON_ERROR_STOP=1", "-f", "-"],
    { input: sql, encoding: "utf8", windowsHide: true });
  if (result.error) throw new Error("psql is required for --local-stack: " + result.error.message);
  if (result.status !== 0) throw new Error("psql failed: " + (result.stderr || "").trim());
  return result.stdout;
}

async function rehearseLocalStack(tracked, candidates) {
  const cwd = fileURLToPath(root);
  const reset = spawnSync("supabase", ["db", "reset", "--local", "--no-seed"], { cwd, stdio: "inherit", windowsHide: true, shell: process.platform === "win32" });
  if (reset.status !== 0) throw new Error("supabase db reset --local failed; is `supabase start` running?");
  for (const file of candidates) {
    const sql = (await readFile(new URL("supabase/candidates/" + file, root), "utf8")).replaceAll("\r\n", "\n");
    const { version, name } = parseVersioned(file);
    // One transaction per candidate, recorded like apply_migration records it.
    localPsql(`begin;\n${sql}\n;insert into supabase_migrations.schema_migrations(version, name) values ('${version}', '${name}');\ncommit;\n`);
  }
  const ledger = JSON.parse(localPsql(`select coalesce(json_agg(json_build_object('version', version, 'name', name) order by version), '[]') from supabase_migrations.schema_migrations;`));
  const [fingerprintLine, ...probeLines] = localPsql([FINGERPRINT_SETUP, FINGERPRINT_QUERY,
    rlsProbeSql([randomUUID()], probeTables)].join("\n")).trim().split("\n");
  return { applied: [...tracked, ...candidates], skipped: [], ledger,
    fingerprint: JSON.parse(fingerprintLine), probe: probeLines.map(line => JSON.parse(line)) };
}

// Checks a hosted or local ledger export ([{version, name}]) against this
// checkout: every tracked migration, including the scheduler, plus `candidates`.
export async function checkLedgerExport(rows, candidates = []) {
  const state = await pendingInstall();
  return checkLedger(expectedLedger([...state.tracked, ...isolatedSkips.keys()].sort(), candidates), rows);
}

export async function rehearse({ candidates: spec = "all-pending", ledgerFile, localStack = false } = {}) {
  const state = await pendingInstall();
  const candidates = selectCandidates(spec, state);
  const started = Date.now();
  // pendingInstall() leaves the scheduler migration out of `tracked`. A real
  // stack (local or hosted) applies it, so it belongs in those ledgers.
  const everyTracked = [...state.tracked, ...isolatedSkips.keys()].sort();
  const tracked = localStack ? everyTracked : state.tracked;
  const run = localStack ? await rehearseLocalStack(tracked, candidates) : await rehearseIsolated(tracked, candidates);
  if (!localStack) run.skipped = [...isolatedSkips].map(([file, reason]) => ({ file, reason }));
  const ledgerCheck = checkLedger(expectedLedger(tracked, candidates), run.ledger);
  const externalLedger = ledgerFile
    ? { file: ledgerFile, ...await checkLedgerExport(JSON.parse(await readFile(ledgerFile, "utf8")), candidates) }
    : null;
  const report = {
    kind: "migration-rehearsal",
    mode: localStack ? "local supabase stack (127.0.0.1)" : "isolated PGlite",
    ranAt: new Date().toISOString(),
    seconds: Math.round((Date.now() - started) / 1000),
    commit: gitHead(),
    trackedMigrations: tracked.length,
    installedCandidateCopies: state.copies.size,
    candidates,
    candidatesNeedingNewVersion: needsNewVersion(tracked, candidates),
    skipped: run.skipped,
    ledger: { rows: run.ledger.length, ...ledgerCheck },
    externalLedger,
    schema: summarize(run.fingerprint),
    rlsProbe: { tables: probeTables, result: run.probe, leaks: probeLeaks(run.probe) },
  };
  report.ok = ledgerCheck.ok && !report.rlsProbe.leaks.length && (!externalLedger || externalLedger.ok);
  return report;
}

function gitHead() {
  const result = spawnSync("git", ["rev-parse", "HEAD"], { cwd: fileURLToPath(root), encoding: "utf8", windowsHide: true });
  return result.status === 0 ? result.stdout.trim() : null;
}

export function parseArgs(argv) {
  const options = { candidates: "all-pending", report: "build/release-rehearsal/migration-report.json" };
  for (let i = 0; i < argv.length; i++) {
    const flag = argv[i], value = () => {
      if (i + 1 >= argv.length) throw new Error(flag + " needs a value");
      return argv[++i];
    };
    if (flag === "--candidates") {
      const v = value();
      options.candidates = v === "all-pending" || v === "none" ? v : v.split(",");
    } else if (flag === "--candidates-file") options.candidatesFile = value();
    else if (flag === "--ledger") options.ledgerFile = value();
    else if (flag === "--report") options.report = value();
    else if (flag === "--local-stack") options.localStack = true;
    else throw new Error("Unknown option " + flag);
  }
  return options;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const options = parseArgs(process.argv.slice(2));
  if (options.candidatesFile) {
    options.candidates = (await readFile(options.candidatesFile, "utf8")).split(/\r?\n/)
      .map(line => line.replace(/#.*/, "").trim()).filter(Boolean);
  }
  const report = await rehearse(options);
  await mkdir(dirname(resolve(options.report)), { recursive: true });
  await writeFile(options.report, JSON.stringify(report, null, 2) + "\n");
  console.log(`${report.ok ? "PASS" : "FAIL"}: ${report.ledger.rows} ledger rows, ${report.candidates.length} candidates, ` +
    `${report.ledger.unknown.length} unknown, ${report.ledger.missing.length} missing. Report: ${options.report}`);
  process.exitCode = report.ok ? 0 : 1;
}
