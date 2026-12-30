// Signed-in users read exact amounts through views that run
// sales.flow_exact_json. The function calls itself by name in a schema readers
// cannot enter, which used to fail on a connection that had not used it yet.
// No hosted database, credentials or account is touched.
import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";

let db;
before(async () => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  db = await openIsolatedDatabase();
  await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
  await db.exec(`create view public.exact_amount with (security_invoker = true) as
      select sales.flow_exact_json('{"total":1.50,"lines":[{"amount":2.25}]}'::jsonb) as detail;
    grant select on public.exact_amount to authenticated;`);
});
after(() => db?.close());

// Changing the function drops its compiled copy, as on a new connection.
async function readOnNewConnection() {
  await db.exec("alter function sales.flow_exact_json(jsonb) cost 101; alter function sales.flow_exact_json(jsonb) cost 100;");
  await db.exec("set role authenticated");
  try { return (await db.query("select detail from public.exact_amount")).rows[0].detail; }
  finally { await db.exec("reset role"); }
}

test("a signed-in user reads exact amounts on a new connection", async () => {
  assert.deepEqual(await readOnNewConnection(), { total: "1.50", lines: [{ amount: "2.25" }] });
});

test("running the helper as its owner is what allows it", async () => {
  await db.exec("alter function sales.flow_exact_json(jsonb) security invoker");
  try { await assert.rejects(readOnNewConnection(), /permission denied for schema sales/); }
  finally { await db.exec("alter function sales.flow_exact_json(jsonb) security definer"); }
});

test("the sales schema and its tables stay closed to direct reads", async () => {
  await db.exec("set role authenticated");
  try {
    await assert.rejects(db.query("select * from sales.customer_credit_exposures"), { code: "42501" });
    await assert.rejects(db.query("select sales.flow_exact_json('{}')"), { code: "42501" });
  } finally { await db.exec("reset role"); }
  const helper = (await db.query(`select p.proconfig, p.provolatile, l.lanname,
      has_function_privilege('anon', p.oid, 'EXECUTE') as anonymous
    from pg_proc p join pg_language l on l.oid = p.prolang
    where p.oid = 'sales.flow_exact_json(jsonb)'::regprocedure`)).rows[0];
  assert.deepEqual(helper, { proconfig: ['search_path=""'], provolatile: "i", lanname: "plpgsql", anonymous: false });
});
