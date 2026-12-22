import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile, readdir } from "node:fs/promises";
import test from "node:test";
import { pendingInstall } from "../../supabase/tests/isolated_database.mjs";
import { parseVersioned, rehearse } from "./migration-rehearsal.mjs";

const root = new URL("../../", import.meta.url);
const changes = [
  "20261221000100_settlement_business_dates.sql",
  "20261221000200_supplier_payment_policy.sql",
  "20261221000300_manager_locations.sql",
  "20261221000400_group_reporting.sql",
  "20261221000500_enrollment_review.sql",
  "20261221000600_asset_sources.sql",
];

test("the recorded development install maps to the nine earlier candidates in order", async () => {
  const record = JSON.parse(await readFile(new URL(
    "docs/verification/dev-install-20261216/installation-record.json", root), "utf8"));
  const { migrationsBefore, migrationsAfter, lastBefore } = record.ledger;
  const earlier = (await readdir(new URL("supabase/migrations/", root)))
    .filter(file => file.endsWith(".sql") && file <= lastBefore + ".sql").sort();
  assert.equal(earlier.length, migrationsBefore);
  assert.equal(earlier.at(-1), lastBefore + ".sql");
  assert.equal(migrationsBefore + record.installed.length, migrationsAfter);
  const sources = new Set();
  let previous = parseVersioned(earlier.at(-1)).version;
  for (const row of record.installed) {
    assert.match(row.version, /^\d{14}$/);
    assert.ok(row.version > previous);
    previous = row.version;
    assert.equal(parseVersioned(row.candidate).name, row.name);
    assert.ok(!sources.has(row.candidate));
    sources.add(row.candidate);
    // The connector recorded the SQL statement without the file's final LF.
    // Compare against its historical checksum, preserving other whitespace.
    const sql = (await readFile(new URL("supabase/candidates/" + row.candidate, root), "utf8"))
      .replaceAll("\r\n", "\n").replace(/\n$/, "");
    assert.equal(sql.length, row.length, row.candidate);
    assert.equal(createHash("md5").update(sql).digest("hex"), row.ledgerMd5, row.candidate);
  }
  assert.ok(changes.every(file => parseVersioned(file).version > previous));
});

test("the group pilot installs without selecting pending payroll, tax or opening candidates",
  { timeout: 15 * 60 * 1000 }, async () => {
    const state = await pendingInstall();
    const selected = changes.filter(file => !state.installed.includes(file));
    const report = await rehearse({ candidates: selected });
    assert.equal(report.ok, true, JSON.stringify(report.ledger));
    assert.deepEqual(report.candidates, selected);
    assert.deepEqual(report.candidatesNeedingNewVersion, []);
    assert.deepEqual(report.rlsProbe.leaks, []);
  });
