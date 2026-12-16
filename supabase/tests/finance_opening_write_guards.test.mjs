// The finance opening candidates must put the organization write lock on their
// own tenant tables. Organization lifecycle is installed (tracked migrations),
// and no LK candidate, whose install_write_guards() call used to cover these
// tables, is applied here. Without the lock, organization freeze and purge
// refuse with ORGANIZATION_INVENTORY_NOT_READY.
import assert from "node:assert/strict";
import test from "node:test";
import { applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";

const importCandidate = "20261217100000_finance_opening_import.sql";
const reversalCandidate = "20261217101000_finance_opening_reversal.sql";

async function unguarded(db) {
  return (await db.query(`select c.oid::regclass::text as name from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'finance' and c.relname like 'opening\\_%' and c.relkind = 'r'
      and not exists (select 1 from pg_trigger t where t.tgrelid = c.oid and t.tgname = 'organization_write_lock'
        and t.tgfoid = 'organization_lifecycle.check_write()'::regprocedure and t.tgenabled in ('O', 'A'))
    order by 1`)).rows.map(row => row.name);
}

async function openingTables(db) {
  return (await db.query(`select c.oid::regclass::text as name from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'finance' and c.relname like 'opening\\_%' and c.relkind = 'r' order by 1`)).rows.map(row => row.name);
}

test("finance opening candidates lock their own tables without any LK candidate", async () => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  assert.ok(pending.includes(importCandidate) && pending.includes(reversalCandidate), "both finance candidates are pending");
  assert.ok(tracked.some(name => name.endsWith("_organization_lifecycle.sql")), "organization lifecycle is tracked");
  const db = await openIsolatedDatabase();
  try {
    // The LK candidates are installed (tracked copies) and also call install_write_guards(); leave them out.
    await applySqlFiles(db, tracked.filter(name => !/^\d{14}_lk_[a-z_]+\.sql$/.test(name)).map(name => [name, migrations]));
    assert.deepEqual(await openingTables(db), [], "no finance opening table before the candidates");

    await applySqlFiles(db, [[importCandidate, candidates]]);
    assert.deepEqual(await openingTables(db), ["finance.opening_batches", "finance.opening_lines"]);
    assert.deepEqual(await unguarded(db), [], "the import candidate locks its tables");

    await applySqlFiles(db, [[reversalCandidate, candidates]]);
    assert.deepEqual(await openingTables(db), ["finance.opening_batches", "finance.opening_lines",
      "finance.opening_reversal_lines", "finance.opening_reversals"]);
    assert.deepEqual(await unguarded(db), [], "the reversal candidate locks its tables");

    assert.equal((await db.query("select to_regclass('people_payroll.statutory_rule_sets') is null as absent")).rows[0].absent,
      true, "no LK candidate is applied");
    await db.query("select organization_lifecycle.assert_inventory()");
  } finally {
    await db.close();
  }
});
