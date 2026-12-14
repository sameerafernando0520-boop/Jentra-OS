// Runs the Phase 6 migration rehearsal in PGlite: every tracked migration and
// every pending candidate on an empty database, ledger checked, report written.
import assert from "node:assert/strict";
import { readdir } from "node:fs/promises";
import test from "node:test";
import { compareFingerprints, rlsProbeSql } from "./fingerprint.mjs";
import {
  checkLedger, checkLedgerExport, expectedLedger, localPsql, needsNewVersion, parseArgs, rehearse,
  selectCandidates,
} from "./migration-rehearsal.mjs";

const state = {
  pending: ["20261104090000_a.sql", "20261201120000_b.sql"],
  installed: ["20261023090000_c.sql"],
  allCandidates: ["20261023090000_c.sql", "20261104090000_a.sql", "20261201120000_b.sql"],
};

test("candidate selection refuses installed, unknown and repeated candidates", () => {
  assert.deepEqual(selectCandidates("all-pending", state), state.pending);
  assert.deepEqual(selectCandidates("none", state), []);
  assert.deepEqual(selectCandidates(["20261201120000_b.sql", "20261104090000_a.sql"], state),
    ["20261104090000_a.sql", "20261201120000_b.sql"]);
  assert.throws(() => selectCandidates(["20261023090000_c.sql"], state), /already installed/);
  assert.throws(() => selectCandidates(["20991231000000_x.sql"], state), /not a candidate/);
  assert.throws(() => selectCandidates(["20261104090000_a.sql", "20261104090000_a.sql"], state), /twice/);
});

test("ledger check finds unknown, renamed, missing and duplicate versions", () => {
  const expected = expectedLedger(["20260101000000_one.sql", "20260102000000_two.sql"], ["20260103000000_three.sql"]);
  const good = expected.map(({ version, name }) => ({ version, name }));
  assert.equal(checkLedger(expected, good).ok, true);
  const bad = checkLedger(expected, [
    { version: "20260101000000", name: "one" },
    { version: "20260102000000", name: "renamed" },
    { version: "20260199000000", name: "stray" },
    { version: "20260199000000", name: "stray" },
  ]);
  assert.equal(bad.ok, false);
  assert.deepEqual(bad.unknown, ["20260102000000_renamed", "20260199000000_stray", "20260199000000_stray"]);
  assert.deepEqual(bad.missing, ["20260103000000_three.sql"]);
  assert.deepEqual(bad.duplicateLedgerVersions, ["20260199000000"]);
  const clash = checkLedger(expectedLedger(["20260101000000_one.sql"], ["20260101000000_other.sql"]), []);
  assert.deepEqual(clash.duplicateFileVersions, ["20260101000000"]);
});

test("candidates older than the newest tracked migration need a new version", () => {
  assert.deepEqual(needsNewVersion(["20261118104021_x.sql"], ["20261104090000_a.sql", "20261201120000_b.sql"]),
    ["20261104090000_a.sql"]);
});

test("the local variant only reaches 127.0.0.1", () => {
  assert.throws(() => localPsql("select 1", { url: "postgresql://postgres:x@db.example.supabase.co:5432/postgres" }),
    /non-local/);
  let called;
  localPsql("select 1", { run: (cmd, args, options) => (called = { cmd, args, options }, { status: 0, stdout: "1\n" }) });
  assert.equal(called.cmd, "psql");
  assert.match(called.args[0], /@127\.0\.0\.1:54322\//);
  assert.equal(called.options.input, "select 1");
});

test("argument parsing", () => {
  assert.deepEqual(parseArgs(["--candidates", "a.sql,b.sql", "--local-stack", "--report", "r.json"]),
    { candidates: ["a.sql", "b.sql"], report: "r.json", localStack: true });
  assert.throws(() => parseArgs(["--linked"]), /Unknown option/);
  assert.throws(() => parseArgs(["--ledger"]), /needs a value/);
});

test("fingerprint comparison and RLS probe guards", () => {
  const a = { tables: { "core.t": { rows: 2, rls: true, forced: true } }, policyCount: 1, policySha: "x", functionCount: 1, functionGrantSha: "y" };
  assert.deepEqual(compareFingerprints(a, structuredClone(a)), []);
  const b = structuredClone(a);
  b.tables["core.t"].rows = 1; b.policySha = "z"; b.tables["core.u"] = { rows: 0, rls: false, forced: false };
  assert.deepEqual(compareFingerprints(a, b), ["core.t: rows 2 -> 1", "core.u: only after restore", "policySha: x -> z"]);
  assert.throws(() => rlsProbeSql(["x'; drop table t; --"], ["core.t"]), /Not a user id/);
  assert.throws(() => rlsProbeSql(["00000000-0000-0000-0000-000000000000"], ["core.t; drop"]), /Not a table/);
});

test("full rehearsal: tracked migrations and every pending candidate apply with a clean ledger",
  { timeout: 15 * 60 * 1000 }, async () => {
    const report = await rehearse({ candidates: "all-pending" });
    assert.equal(report.ok, true, JSON.stringify(report.ledger));
    assert.ok(report.candidates.length > 0);
    assert.equal(report.ledger.rows, report.trackedMigrations + report.candidates.length);
    assert.deepEqual(report.skipped.map(s => s.file), ["20261009123000_wave5_supabase_schedule.sql"]);
    assert.ok(report.schema.tables > 100 && report.schema.rlsEnabled > 100, JSON.stringify(report.schema));
    assert.equal(report.rlsProbe.result.length, 1);
    assert.deepEqual(report.rlsProbe.leaks, []);
    assert.equal(report.rlsProbe.result[0]["core.tenants"], 0);
  });

test("a ledger export is checked against every tracked migration, the scheduler included", async () => {
  const tracked = (await readdir(new URL("../../supabase/migrations/", import.meta.url))).filter(f => f.endsWith(".sql")).sort();
  const rows = tracked.map(f => ({ version: f.slice(0, 14), name: f.slice(15, -4) }));
  assert.equal((await checkLedgerExport(rows)).ok, true);
  const stray = await checkLedgerExport([...rows, { version: "20991231000000", name: "unknown" }]);
  assert.deepEqual(stray.unknown, ["20991231000000_unknown"]);
  const short = await checkLedgerExport(rows, ["20261201120000_identity_tables_force_rls.sql"]);
  assert.deepEqual(short.missing, ["20261201120000_identity_tables_force_rls.sql"]);
});
