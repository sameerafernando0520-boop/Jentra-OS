// Wave 5 project URL candidate (20261212090000_wave5_project_url.sql) on the
// next hosted install: tracked migrations, the scheduler migration, then every
// pending candidate. PGlite has no Vault, pg_cron or pg_net, so minimal local
// stand-ins record what would be read, unscheduled or sent. No hosted
// database, credentials or account is touched.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";

const candidate = "20261212090000_wave5_project_url.sql";
const scheduler = "20261009123000_wave5_supabase_schedule.sql";
const developmentRef = "xpdoufauvrbdmxgngetv";
const configured = "https://w5rollbackfixture000.supabase.co";
// The runtime the installed scheduler serves.
const runtime = "778237e3-3d4e-4871-8cc9-e08b07b989c7";
const ids = {
  owner: "5d0b8f8e-5c1a-4c55-9f61-0a6f2f6f0001",
  tenant: "5d0b8f8e-5c1a-4c55-9f61-0a6f2f6f0002",
  entity: "5d0b8f8e-5c1a-4c55-9f61-0a6f2f6f0003",
  branch: "5d0b8f8e-5c1a-4c55-9f61-0a6f2f6f0004",
  // The receiver's accept subscription, fixed in api.wave5_edge_control.
  accept: "58699e8a-28fd-4356-8cad-87ce46e17ddd",
};
const scheduleKey = "c".repeat(64);

const stubs = `
  create schema vault;
  create table vault.secrets(id uuid primary key default gen_random_uuid(), name text unique, secret text not null);
  create view vault.decrypted_secrets as select id, name, secret as decrypted_secret from vault.secrets;
  create schema cron;
  create table cron.job(jobid bigint primary key, jobname text);
  create function cron.unschedule(bigint) returns boolean language sql as
    $$ delete from cron.job where jobid = $1 returning true $$;
  create schema net;
  create table net.sent(id bigserial primary key, url text not null, headers jsonb, body jsonb);
  create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}',
    headers jsonb default '{}', timeout_milliseconds integer default 5000) returns bigint
    language sql as $$ insert into net.sent(url, headers, body) values ($1, $4, $2) returning id $$;
`;

async function installAll() {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  assert.ok(pending.includes(candidate), candidate + " is pending.");
  assert.ok(!tracked.includes(scheduler), "pendingInstall leaves the scheduler migration out.");
  const db = await openIsolatedDatabase();
  await db.exec(stubs);
  await applySqlFiles(db, tracked.map(name => [name, migrations]));
  // The scheduler migration without its two extensions, which the stand-ins replace.
  const schedulerSql = (await readFile(new URL(scheduler, migrations), "utf8")).replaceAll("\r\n", "\n")
    .split("\n").filter(line => !/^create extension if not exists pg_(cron|net)\b/.test(line)).join("\n");
  await db.exec(schedulerSql);
  const at = pending.indexOf(candidate);
  await applySqlFiles(db, pending.slice(0, at).map(name => [name, candidates]));
  const before = await hardCoded(db);
  await applySqlFiles(db, pending.slice(at).map(name => [name, candidates]));
  return { db, before };
}

const hardCoded = async db => (await db.query(`select n.nspname || '.' || p.proname as name
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where p.prosrc like '%' || $1 || '%' order by 1`, [developmentRef])).rows.map(row => row.name);

const setUrl = (db, value) => value === null
  ? db.query("delete from vault.secrets where name = 'jentra_project_url'")
  : db.query(`insert into vault.secrets(name, secret) values ('jentra_project_url', $1)
      on conflict (name) do update set secret = excluded.secret`, [value]);

const asWorker = db => db.exec(`select set_config('request.jwt.claims', '{"role":"service_role"}', false)`);

async function fixture(db) {
  await db.query("insert into auth.users(id, email) values ($1, 'w5-url-owner@example.invalid')", [ids.owner]);
  await db.query("insert into core.tenants(id, name, slug, created_by) values ($1, 'W5 URL', 'w5-url', $2)", [ids.tenant, ids.owner]);
  await db.query(`insert into core.legal_entities(id, tenant_id, name, code, currency_code, timezone, rounding_scale, created_by)
    values ($1, $2, 'W5 URL', 'W5URL', 'LKR', 'UTC', 6, $3)`, [ids.entity, ids.tenant, ids.owner]);
  await db.query(`insert into core.branches(id, tenant_id, legal_entity_id, name, code, created_by)
    values ($1, $2, $3, 'W5 URL', 'W5U', $4)`, [ids.branch, ids.tenant, ids.entity, ids.owner]);
  await db.query(`insert into intelligence_control.runtime_worker_scopes(runtime_id, tenant_id, legal_entity_id, branch_id, enabled, expires_at)
    values ($1, $2, $3, $4, true, statement_timestamp() + interval '1 hour')`, [runtime, ids.tenant, ids.entity, ids.branch]);
  const { rows: [secret] } = await db.query(
    "insert into vault.secrets(name, secret) values ('w5-url-schedule', $1) returning id", [scheduleKey]);
  await db.query(`insert into intelligence_control.edge_authorities(runtime_id, enabled, expires_at, schedule_secret_id, schedule_secret_hash, publishable_key)
    values ($1, true, statement_timestamp() + interval '1 hour', $2, encode(extensions.digest($3, 'sha256'), 'hex'), $4)`,
    [runtime, secret.id, scheduleKey, "p".repeat(64)]);
}

// A receiver payload that passes the contract checks before the subscription lookup.
const receiveProbe = db => db.query(`select api.wave5_edge_control($1, 'receive_probe', (
  with event as (select jsonb_build_object('eventId', gen_random_uuid()) as value)
  select jsonb_build_object('event', value, 'mode', 'redirect', 'keyVersion', 1,
    'payloadBase64', encode(convert_to(value::text, 'UTF8'), 'base64'),
    'sha256', encode(extensions.digest(convert_to(value::text, 'UTF8'), 'sha256'), 'hex'),
    'timestamp', floor(extract(epoch from statement_timestamp()))::bigint) from event))`, [runtime]);
const receive = db => db.query(`select api.wave5_edge_control($1, 'receive', (
  with event as (select jsonb_build_object('eventId', gen_random_uuid()) as value)
  select jsonb_build_object('event', value, 'mode', 'accept', 'keyVersion', 1,
    'payloadBase64', encode(convert_to(value::text, 'UTF8'), 'base64'),
    'sha256', encode(extensions.digest(convert_to(value::text, 'UTF8'), 'sha256'), 'hex'),
    'timestamp', floor(extract(epoch from statement_timestamp()))::bigint) from event))`, [runtime]);

const malformed = [
  "", "xpdoufauvrbdmxgngetv.supabase.co", "http://w5rollbackfixture000.supabase.co",
  configured + "/", configured + "/functions/v1", "https://w5rollbackfixture000.supabase.co.example.com",
  "https://short.supabase.co", "https://W5ROLLBACKFIXTURE000.supabase.co", "https://w5rollbackfixture000.example.com",
];

test("Wave 5 project URL candidate", async t => {
  const { db, before } = await installAll();
  try {
    await t.test("only the candidate's two functions held the development URL, and none do after it", async () => {
      assert.deepEqual(before, ["api.wave5_edge_control", "intelligence_control.edge_schedule_tick"]);
      assert.deepEqual(await hardCoded(db), []);
    });

    await t.test("signatures, security and grants are unchanged", async () => {
      const { rows } = await db.query(`select p.oid::regprocedure::text as name, p.prosecdef, p.proconfig,
          pg_get_function_result(p.oid) as result,
          has_function_privilege('service_role', p.oid, 'execute') as worker,
          has_function_privilege('authenticated', p.oid, 'execute') as client,
          has_function_privilege('anon', p.oid, 'execute') as anon
        from pg_proc p where p.oid in ('api.wave5_edge_control(uuid,text,jsonb)'::regprocedure,
          'intelligence_control.edge_schedule_tick(text)'::regprocedure,
          'intelligence_control.wave5_project_url()'::regprocedure) order by 1`);
      assert.deepEqual(rows, [
        { name: "api.wave5_edge_control(uuid,text,jsonb)", prosecdef: true, proconfig: ['search_path=""'],
          result: "jsonb", worker: true, client: false, anon: false },
        { name: "intelligence_control.edge_schedule_tick(text)", prosecdef: true, proconfig: ['search_path=""'],
          result: "bigint", worker: false, client: false, anon: false },
        { name: "intelligence_control.wave5_project_url()", prosecdef: true, proconfig: ['search_path=""'],
          result: "text", worker: false, client: false, anon: false },
      ]);
    });

    await fixture(db);

    await t.test("the scheduler fails closed and sends nothing without a valid configured URL", async () => {
      await setUrl(db, null);
      await assert.rejects(db.query("select intelligence_control.edge_schedule_tick('health')"), /PROJECT_URL_UNAVAILABLE/);
      for (const value of malformed) {
        await setUrl(db, value);
        await assert.rejects(db.query("select intelligence_control.edge_schedule_tick('health')"), /PROJECT_URL_UNAVAILABLE/, value);
      }
      assert.equal((await db.query("select count(*)::int as n from net.sent")).rows[0].n, 0);
    });

    await t.test("the scheduler sends to the configured project only", async () => {
      await setUrl(db, configured);
      const { rows: [tick] } = await db.query("select intelligence_control.edge_schedule_tick('health') as id");
      assert.ok(tick.id);
      const { rows } = await db.query("select url, headers->>'x-jentra-schedule-key' as key, body->>'kind' as kind from net.sent");
      assert.deepEqual(rows, [{ url: configured + "/functions/v1/wave5-runtime/schedule", key: scheduleKey, kind: "health" }]);
    });

    await t.test("a stopped authority still stops without a configured URL", async () => {
      await setUrl(db, null);
      await db.query("update intelligence_control.runtime_worker_scopes set enabled = false where runtime_id = $1", [runtime]);
      const { rows: [tick] } = await db.query("select intelligence_control.edge_schedule_tick('health') as id");
      assert.equal(tick.id, null);
      assert.equal((await db.query("select enabled from intelligence_control.edge_authorities where runtime_id = $1", [runtime])).rows[0].enabled, false);
      await db.query("update intelligence_control.runtime_worker_scopes set enabled = true where runtime_id = $1", [runtime]);
      await db.query("update intelligence_control.edge_authorities set enabled = true where runtime_id = $1", [runtime]);
      assert.equal((await db.query("select count(*)::int as n from net.sent")).rows[0].n, 1);
    });

    await t.test("the receiver matches subscriptions against the configured URL", async () => {
      await db.query("insert into intelligence_control.integration_hosts values ('w5rollbackfixture000.supabase.co'), ($1)",
        [developmentRef + ".supabase.co"]);
      await db.query(`insert into intelligence_control.integration_subscriptions(id, tenant_id, legal_entity_id, branch_id, created_by, url, hostname, key_ref)
        values ($1, $2, $3, $4, $5, $6, 'w5rollbackfixture000.supabase.co', 'w5/runtime/20261008/delivery/v1'),
               ('2bdbd842-5b94-464b-85fc-22d722498831', $2, $3, $4, $5, $7, $8, 'w5/runtime/20261008/delivery/v1')`,
        [ids.accept, ids.tenant, ids.entity, ids.branch, ids.owner, configured + "/functions/v1/wave5-receiver/accept",
          "https://" + developmentRef + ".supabase.co/functions/v1/wave5-receiver/redirect", developmentRef + ".supabase.co"]);
      await asWorker(db);
      try {
        await setUrl(db, null);
        await assert.rejects(receive(db), /PROJECT_URL_UNAVAILABLE/);
        await setUrl(db, "https://" + developmentRef + ".supabase.co/");
        await assert.rejects(receive(db), /PROJECT_URL_UNAVAILABLE/);
        await setUrl(db, configured);
        // The configured URL matches the accept subscription, so the lookup
        // passes and the receiver moves on to the event contract.
        await assert.rejects(receive(db), /EVENT_CONTRACT_MISMATCH/);
        // A subscription registered with the development URL no longer matches.
        await assert.rejects(receiveProbe(db), /INTEGRATION_ACCESS_DENIED/);
        await setUrl(db, "https://abcdefghijklmnopqrst.supabase.co");
        await assert.rejects(receive(db), /INTEGRATION_ACCESS_DENIED/);
      } finally {
        await db.exec(`select set_config('request.jwt.claims', '', false)`);
      }
      assert.equal((await db.query("select count(*)::int as n from intelligence_control.edge_receiver_receipts")).rows[0].n, 0);
    });
  } finally {
    await db.close();
  }
});
