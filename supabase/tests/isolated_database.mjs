// Shared local PGlite fixture for the candidate suites. Auth and Storage are
// minimal stand-ins. No hosted database, credentials or account is touched.
import { pathToFileURL } from "node:url";
import { installedCopies } from "../candidates/installed_candidates.mjs";

const defaultRuntime = new URL("../../build/launch-validation-runtime/node_modules/@electric-sql/pglite/dist/index.js", import.meta.url);

// Application order of the organization control candidates.
export const organizationCandidates = [
  "20261105100000_organization_availability.sql",
  "20261105101000_platform_organization_control.sql",
  "20261105102000_organization_identity.sql",
  "20261105103000_platform_organization_activity.sql",
  "20261105110000_organization_lifecycle.sql",
  "20261106090000_organization_department_accounts.sql",
  "20261106100000_subscription_checkout.sql",
  "20261106101000_subscription_handover.sql",
  "20261106102000_platform_operator_identity.sql",
  "20261106103000_system_provisioning.sql",
  "20261106104000_managed_hr_identity.sql",
  "20261106105000_system_username_cutover.sql",
  "20261106106000_managed_login_membership_bridge.sql",
  "20261114090000_organization_creation_control.sql",
  "20261114100000_people_access_hardening.sql",
  "20261114110000_people_leave_range.sql",
  "20261117090000_field_sales_reps.sql",
  "20261117100000_field_sales_visits.sql",
  "20261215090000_lk_statutory_payroll.sql",
  "20261215091000_lk_statutory_returns.sql",
  "20261215092000_lk_vat_workpaper.sql",
  "20261215093000_lk_sscl_workpaper.sql",
  "20261215094000_lk_wht_schedule.sql",
  "20261202090000_department_branch_scope.sql",
];

// Candidates in the list above that build on Field Sales. Suites that install
// organization control without Field Sales leave them out.
export const fieldSalesCandidates = new Set([
  "20261117090000_field_sales_reps.sql",
  "20261117100000_field_sales_visits.sql",
]);

// Organization creation control blocks self-created organizations by default.
// The older suites build their fixtures through api.bootstrap_tenant, so they
// switch the rule off after organization_creation_control.assertions.mjs has
// checked the installed default. No-op when that candidate is not installed.
export async function allowLegacySelfServiceFixtures(db) {
  await db.exec(`do $$ begin
    if to_regclass('billing.subscription_checkout_settings') is not null then
      update billing.subscription_checkout_settings set enforce_checkout = false;
    end if;
  end $$;`);
}

// Field Sales is a module that starts switched off on every package. The
// Field Sales exercises predate the switch, so they turn it on for all packages.
export async function enableFieldSalesModule(db) {
  await db.exec(`insert into billing.plan_entitlements (plan_code, entitlement_code, enabled)
    select code, 'module.field_sales', true from billing.plans
    on conflict (plan_code, entitlement_code) do update set enabled = true;`);
}

async function isolatedInstance(loadDataDir) {
  const runtime = process.env.JENTRA_PGLITE_MODULE ? pathToFileURL(process.env.JENTRA_PGLITE_MODULE) : defaultRuntime;
  const { PGlite } = await import(runtime.href);
  const { pgcrypto } = await import(new URL("contrib/pgcrypto.js", runtime).href);
  const { btree_gist } = await import(new URL("contrib/btree_gist.js", runtime).href);
  return PGlite.create({ extensions: { pgcrypto, btree_gist }, loadDataDir });
}

// A restored data directory already contains the synthetic roles and schemas.
export async function restoreIsolatedDatabase(archive) {
  if (!(archive instanceof Blob) || archive.size === 0) throw Error("Expected a PGlite backup.");
  return isolatedInstance(archive);
}

export async function openIsolatedDatabase() {
  const db = await isolatedInstance();
  await bootstrapIsolatedRoles(db);
  return db;
}

// Only for newly-created, disposable databases. The native contention
// rehearsal uses the same simulated Auth and Storage contracts as PGlite.
export async function bootstrapIsolatedRoles(db) {
  await db.exec(`
    create role anon;
    create role authenticated;
    create role service_role bypassrls;
    create role authenticator;
    create schema extensions;
    create schema auth;
    create schema storage;
    create table storage.buckets(id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
    create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text,
      updated_at timestamptz default now(), version text, owner_id text, metadata jsonb);
    alter table storage.objects enable row level security;
    grant usage on schema storage to authenticated;
    grant select,insert,update on storage.objects to authenticated;
    create table auth.users(id uuid primary key,email text,email_confirmed_at timestamptz,
      raw_user_meta_data jsonb default '{}',raw_app_meta_data jsonb default '{}',
      encrypted_password text, deleted_at timestamptz, banned_until timestamptz,
      is_sso_user boolean not null default false, created_at timestamptz default clock_timestamp());
    create table auth.sessions(id uuid primary key,user_id uuid not null references auth.users(id) on delete cascade,
      not_after timestamptz,created_at timestamptz not null default clock_timestamp());
    create function auth.jwt() returns jsonb language sql stable as $$
      select coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb
    $$;
    create function auth.uid() returns uuid language sql stable as $$select (auth.jwt()->>'sub')::uuid$$;
    create function auth.role() returns text language sql stable as $$select auth.jwt()->>'role'$$;
    grant usage on schema auth,extensions to authenticated,anon,service_role;
  `);
}

// Applies SQL files in order. Each entry is [file name, directory URL].
export async function applySqlFiles(db, entries) {
  const { readFile } = await import("node:fs/promises");
  for (const [name, directory] of entries) {
    try { await db.exec((await readFile(new URL(name, directory), "utf8")).replaceAll("\r\n", "\n")); }
    catch (error) {
      throw new Error("Migration " + name + ": " + error.message +
        (error.where ? " (" + error.where + ")" : ""), { cause: error });
    }
  }
}

// Tracked migrations, which include the installed candidates' copies, and every
// candidate not installed yet, in timestamp order. Suites that apply installed
// candidates themselves start from `baseline` (the tracked migrations without
// those copies) and take `allCandidates` instead of `pending`.
export async function pendingInstall() {
  const { readdir } = await import("node:fs/promises");
  const migrations = new URL("../migrations/", import.meta.url);
  const candidates = new URL("../candidates/", import.meta.url);
  const tracked = (await readdir(migrations)).filter(name => name.endsWith(".sql") &&
    // Scheduler installation needs pg_cron and pg_net.
    name !== "20261009123000_wave5_supabase_schedule.sql").sort();
  const copies = await installedCopies();
  const installed = [...copies.values()].sort();
  // Candidates through 20261020 are assurance, already ordinary migrations.
  const allCandidates = (await readdir(candidates)).filter(name => /^\d{14}_.+\.sql$/.test(name) && name > "20261020999999").sort();
  const pending = allCandidates.filter(name => !installed.includes(name));
  const baseline = tracked.filter(name => !copies.has(name));
  return { migrations, candidates, tracked, pending, copies, installed, baseline, allCandidates };
}
