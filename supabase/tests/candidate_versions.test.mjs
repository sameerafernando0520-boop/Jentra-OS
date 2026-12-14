// Every candidate that is not installed yet must sort after the newest tracked
// migration. `supabase db push` refuses a local migration older than the
// remote ledger's newest version (or needs --include-all), and the isolated
// suites apply pending candidates after every tracked migration, so an older
// version would rehearse an order that cannot happen. No two candidates, and
// no candidate and tracked migration, may share a version either.
import assert from "node:assert/strict";
import { readdir } from "node:fs/promises";
import test from "node:test";
import { installedCopies } from "../candidates/installed_candidates.mjs";

const versioned = /^\d{14}_.+\.sql$/;
const version = name => name.slice(0, 14);

export function versionProblems(tracked, candidates, installed) {
  const newest = tracked.map(version).sort().at(-1);
  const problems = [];
  const pending = candidates.filter(name => !installed.includes(name));
  for (const name of pending) {
    if (version(name) <= newest) problems.push(name + " is not after the newest tracked migration " + newest + ".");
  }
  const seen = new Map(tracked.map(name => [version(name), name]));
  for (const name of pending) {
    const other = seen.get(version(name));
    if (other) problems.push(name + " shares its version with " + other + ".");
    seen.set(version(name), name);
  }
  return problems;
}

test("pending candidates sort after the newest tracked migration", async () => {
  const tracked = (await readdir(new URL("../migrations/", import.meta.url))).filter(name => versioned.test(name));
  // Candidates through 20261020 (assurance) are ordinary tracked migrations.
  const candidates = (await readdir(new URL("../candidates/", import.meta.url)))
    .filter(name => versioned.test(name) && name > "20261020999999");
  const installed = [...(await installedCopies()).values()];
  assert.ok(tracked.length > 0 && candidates.length > installed.length, "there are tracked migrations and pending candidates");
  assert.deepEqual(versionProblems(tracked, candidates, installed), []);
});

test("the guard refuses an old or duplicate pending version", () => {
  const tracked = ["20261118104021_field_sales_visits.sql"];
  const installed = ["20261105100000_organization_availability.sql"];
  assert.deepEqual(versionProblems(tracked, [...installed, "20261213090000_new.sql"], installed), []);
  assert.deepEqual(versionProblems(tracked, [...installed, "20261104090000_finance_opening_import.sql",
    "20261105100000_sales_legal_entity_business_date.sql"], installed), [
    "20261104090000_finance_opening_import.sql is not after the newest tracked migration 20261118104021.",
    "20261105100000_sales_legal_entity_business_date.sql is not after the newest tracked migration 20261118104021.",
  ]);
  assert.deepEqual(versionProblems(tracked, ["20261213090000_a.sql", "20261213090000_b.sql"], []),
    ["20261213090000_b.sql shares its version with 20261213090000_a.sql."]);
});
