// Database fingerprint shared by the migration rehearsal and the backup and
// restore rehearsal: per-table row counts, RLS flags, a hash of every policy
// and of every function grant. Runs unchanged in PGlite and in psql against a
// local Supabase stack. Row counts run as the connecting superuser, so RLS
// does not hide rows.

// Schemas Supabase manages or Postgres owns. Their tables are left out of the
// per-table list, except the few in `platformTables`.
export const managedSchemas = [
  "pg_catalog", "information_schema", "pg_toast", "extensions", "auth", "storage", "realtime",
  "_realtime", "supabase_functions", "supabase_migrations", "graphql", "graphql_public", "vault",
  "net", "cron", "pgsodium", "pgsodium_masks", "pgbouncer", "_analytics", "pgtle", "tiger",
  "topology",
];

// Platform tables the backup must carry: accounts, sessions and the storage
// object index. Missing ones (PGlite has no auth.identities) are skipped.
export const platformTables = ["auth.users", "auth.identities", "storage.buckets", "storage.objects"];

const list = names => names.map(name => `'${name}'`).join(",");

// Run before FINGERPRINT_QUERY in the same session.
export const FINGERPRINT_SETUP = `
create or replace function pg_temp.jentra_row_count(p_table regclass) returns bigint
language plpgsql as $f$
declare n bigint;
begin
  execute format('select count(*) from %s', p_table) into n;
  return n;
end
$f$;
-- Runs with the caller's role, so RLS applies. -1 when the role has no grant.
create or replace function pg_temp.jentra_visible_count(p_table text) returns bigint
language plpgsql as $f$
declare n bigint;
begin
  if to_regclass(p_table) is null then return null; end if;
  execute format('select count(*) from %s', to_regclass(p_table)) into n;
  return n;
exception when insufficient_privilege then
  return -1;
end
$f$;`;

// One row, one column `fingerprint` (jsonb).
export const FINGERPRINT_QUERY = `
with app_tables as (
  select c.oid, n.nspname || '.' || c.relname as name, c.relrowsecurity as rls,
         c.relforcerowsecurity as forced
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where c.relkind in ('r', 'p') and not c.relispartition
    and n.nspname not in (${list(managedSchemas)}) and n.nspname not like 'pg_temp%'
    and n.nspname not like 'pg_toast%'
  union all
  select c.oid, n.nspname || '.' || c.relname, c.relrowsecurity, c.relforcerowsecurity
  from pg_class c join pg_namespace n on n.oid = c.relnamespace
  where n.nspname || '.' || c.relname in (${list(platformTables)})
), policies as (
  select schemaname || '.' || tablename || ':' || policyname || ':' || cmd || ':' ||
         permissive || ':' || array_to_string(roles, ',') || ':' || coalesce(qual, '') || ':' ||
         coalesce(with_check, '') as line
  from pg_policies
  where schemaname not in (${list(managedSchemas.filter(name => name !== "storage"))})
), functions as (
  select n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' ||
         ':' || coalesce(p.proacl::text, 'default') || ':' || p.prosecdef::text as line,
         has_function_privilege('anon', p.oid, 'execute') as anon_execute,
         n.nspname || '.' || p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' as name
  from pg_proc p join pg_namespace n on n.oid = p.pronamespace
  where n.nspname not in (${list(managedSchemas)}) and n.nspname not like 'pg_temp%'
)
select jsonb_build_object(
  'tables', (select coalesce(jsonb_object_agg(name, jsonb_build_object(
      'rows', pg_temp.jentra_row_count(oid), 'rls', rls, 'forced', forced)), '{}') from app_tables),
  'policyCount', (select count(*) from policies),
  'policySha', (select md5(coalesce(string_agg(line, E'\\n' order by line), '')) from policies),
  'functionCount', (select count(*) from functions),
  'functionGrantSha', (select md5(coalesce(string_agg(line, E'\\n' order by line), '')) from functions),
  'anonExecutable', (select coalesce(jsonb_agg(name order by name), '[]') from functions where anon_execute)
) as fingerprint;`;

// Counts what each user can see through RLS, as the authenticated role with
// an AAL2 session. One statement per user, each in its own rolled-back
// transaction, after FINGERPRINT_SETUP in the same session. `tables` are names
// such as "core.tenants"; a missing table gives null, a table without a grant -1.
export function rlsProbeSql(userIds, tables) {
  const checks = tables.map(table => {
    if (!/^[a-z_]+\.[a-z_0-9]+$/.test(table)) throw new Error("Not a table name: " + table);
    return `'${table}', pg_temp.jentra_visible_count('${table}')`;
  });
  return userIds.map(id => {
    if (!/^[0-9a-f-]{36}$/i.test(id)) throw new Error("Not a user id: " + id);
    return `begin;
set local role authenticated;
set local "request.jwt.claims" = '{"sub":"${id}","role":"authenticated","aal":"aal2"}';
select jsonb_build_object('user', '${id}', ${checks.join(", ")}) as probe;
rollback;`;
  }).join("\n");
}

// Differences between two fingerprints, as readable lines. Empty when equal.
export function compareFingerprints(before, after) {
  const differences = [];
  const names = new Set([...Object.keys(before.tables), ...Object.keys(after.tables)]);
  for (const name of [...names].sort()) {
    const a = before.tables[name], b = after.tables[name];
    if (!a) { differences.push(`${name}: only after restore`); continue; }
    if (!b) { differences.push(`${name}: missing after restore`); continue; }
    for (const key of ["rows", "rls", "forced"]) {
      if (String(a[key]) !== String(b[key])) differences.push(`${name}: ${key} ${a[key]} -> ${b[key]}`);
    }
  }
  for (const key of ["policyCount", "policySha", "functionCount", "functionGrantSha"]) {
    if (String(before[key]) !== String(after[key])) differences.push(`${key}: ${before[key]} -> ${after[key]}`);
  }
  return differences;
}

// Short summary for a report: RLS coverage and grants worth a look.
export function summarize(fingerprint) {
  const tables = Object.entries(fingerprint.tables);
  const app = tables.filter(([name]) => !platformTables.includes(name));
  return {
    tables: app.length,
    rowsTotal: app.reduce((sum, [, t]) => sum + Number(t.rows), 0),
    rlsEnabled: app.filter(([, t]) => t.rls).length,
    rlsForced: app.filter(([, t]) => t.forced).length,
    withoutRls: app.filter(([, t]) => !t.rls).map(([name]) => name).sort(),
    policies: Number(fingerprint.policyCount),
    functions: Number(fingerprint.functionCount),
    anonExecutable: fingerprint.anonExecutable,
  };
}

// Command line, for a hosted project the owner connects to with psql:
//   node tools/release-rehearsal/fingerprint.mjs > fingerprint.sql
//   psql "$DB_URL" -X -q -At -f fingerprint.sql > before.json
//   node tools/release-rehearsal/fingerprint.mjs --compare before.json after.json
// The SQL only reads; its helper function lives in the session's temporary schema.
if (process.argv[1] && (await import("node:path")).resolve(process.argv[1]) ===
    (await import("node:url")).fileURLToPath(import.meta.url)) {
  const [flag, a, b] = process.argv.slice(2);
  if (flag === "--compare") {
    const { readFile } = await import("node:fs/promises");
    const load = async file => JSON.parse((await readFile(file, "utf8")).trim());
    const differences = compareFingerprints(await load(a), await load(b));
    console.log(differences.length ? differences.join("\n") : "Identical: row counts, RLS, policies and function grants.");
    process.exitCode = differences.length ? 1 : 0;
  } else if (flag === undefined) {
    console.log(FINGERPRINT_SETUP + "\n" + FINGERPRINT_QUERY);
  } else {
    throw new Error("Unknown option " + flag);
  }
}
