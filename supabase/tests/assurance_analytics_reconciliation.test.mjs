// Phase 5, Assurance and Analytics (docs/development/next-release-plan.md):
// dashboard values reconcile to the transactions under them, and the assurance
// evidence lifecycle holds at the database layer, on the installed state with
// every pending candidate applied.
//
// Analytics: the installed receivables fixture posts invoices, receipts,
// returns, allocations, a foreign-currency settlement with an exchange gain and
// a receivable control mapping change. Then, as the fixture's AAL2 user, the
// suite reads api.wave3_dashboard and reconciles it:
// - AR aging per currency equals the open-item residuals recomputed from the
//   raw allocations;
// - base residuals equal the ledger balance of the receivable control accounts;
// - cash controls equal the ledger balance of their account, or are flagged
//   when the basis is ambiguous.
// Assurance: the installed fixture covers private evidence upload and the
// storage guards, independent review, the evidence cutoff digest, legal holds
// and the A11 metrics against seeded rows. It runs unchanged here.
// CI runs it only through supabase test db, on the migrations alone.
// Hosted evidence (storage bytes on a real project, signed URLs, delivered
// reminder mail) waits for Phase 6.
//
// The fixtures run on the pgTAP stand-in (wave4_tap_stub.mjs), with two more
// stand-ins: has_function, and the unique (bucket_id, name) key that Supabase
// storage has. Synthetic data only; no hosted database or account is touched.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { tapStub } from "./wave4_tap_stub.mjs";

const standIns = `
create function extensions.has_function(p_schema name, p_function name, p_args text[], p_description text) returns text
language sql as $$ select extensions.ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname=p_schema and p.proname=p_function
  and array(select format_type(t,null) from unnest(p.proargtypes) t)=p_args), p_description) $$;
create unique index storage_objects_bucket_name on storage.objects(bucket_id,name);`;

// Runs after the receivables fixture, in its transaction and with its helpers.
const reconcile = `
reset role;
select set_config('request.jwt.claims',jsonb_build_object('sub',pg_temp.fid('actor'),'role','authenticated','aal','aal2')::text,true);
select set_config('request.jwt.claim.sub',pg_temp.fid('actor')::text,true);
set local role authenticated;
select set_config('recon.dashboard',api.wave3_dashboard(pg_temp.fid('tenant'),pg_temp.fid('entity'),pg_temp.fid('branch'))::text,true);
reset role;
create temporary table recon_metric as
  select m->>'kind' kind, m->'data' data from jsonb_array_elements(current_setting('recon.dashboard')::jsonb->'metrics') m;
create temporary table recon_residual as
with item as (select o.* from finance.open_items o where o.tenant_id=pg_temp.fid('tenant') and o.legal_entity_id=pg_temp.fid('entity')
   and o.branch_id=pg_temp.fid('branch') and o.kind='AR' and o.posting_date<=(select (data->>'as_of')::date from recon_metric where kind='ar_aging')),
 live as (select a.* from finance.open_item_allocations a where a.tenant_id=pg_temp.fid('tenant')
   and not exists(select 1 from finance.allocation_reversals r where r.tenant_id=a.tenant_id and r.allocation_id=a.id))
select i.id, i.currency_code,
  i.original_amount+coalesce((select sum(source_amount) from live where source_open_item_id=i.id),0)
   -coalesce((select sum(transaction_amount+write_off+discount_amount) from live where target_open_item_id=i.id),0) amount,
  i.original_base_amount+coalesce((select sum(source_base_amount) from live where source_open_item_id=i.id),0)
   -coalesce((select sum(target_base_amount+adjustment_base_amount) from live where target_open_item_id=i.id),0) base_amount
from item i;

select ok(exists(select 1 from recon_metric where kind='ar_aging'),'reconcile: the AAL2 user sees the AR aging metric');
select ok(exists(select 1 from recon_residual where amount<>0),'reconcile: the fixture leaves open receivables to age');
select is((select coalesce(jsonb_object_agg(currency_code,total order by currency_code),'{}')::text from
  (select b->>'currency_code' currency_code,sum((b->>'amount')::numeric)::text total
   from recon_metric,jsonb_array_elements(data->'buckets') b where kind='ar_aging' group by 1) d),
  (select coalesce(jsonb_object_agg(currency_code,total order by currency_code),'{}')::text from
  (select currency_code,sum(amount)::text total from recon_residual where amount<>0 group by 1) r),
  'reconcile: AR aging totals per currency equal the residuals recomputed from raw allocations');
select is((select sum((b->>'item_count')::int)::int from recon_metric,jsonb_array_elements(data->'buckets') b where kind='ar_aging'),
  (select count(*)::int from recon_residual where amount<>0),'reconcile: aged item counts equal the open items with a residual');
select is((select (data->>'item_count')::int from recon_metric where kind='ar_aging'),(select count(*)::int from recon_residual),
  'reconcile: the aging population is every receivable posted by the as-of date');
select is((select sum((b->>'amount')::numeric)::text from recon_metric,jsonb_array_elements(data->'buckets') b
   where kind='ar_aging' and b->>'bucket'='credit'),
  (select sum(amount)::text from recon_residual r join finance.open_items o on o.id=r.id where o.original_amount<0 and r.amount<>0),
  'reconcile: the credit bucket holds exactly the unapplied credits');
-- The fixture moves the receivable_control mapping to AR-NEW part way; both accounts are control accounts.
select is((select sum(base_amount)::text from recon_residual),
  (select sum(l.base_debit-l.base_credit)::text from finance.journal_lines l join finance.journal_entries j on j.id=l.journal_entry_id
   join finance.accounts a on a.id=l.account_id where j.tenant_id=pg_temp.fid('tenant') and a.code in ('RECEIVABLE_CONTROL','AR-NEW')
   and j.source_type<>'synthetic_control_gap'),
  'reconcile: receivable base residuals equal the receivable control ledger, foreign-currency gains included');
select ok((select count(*) from finance.journal_entries where tenant_id=pg_temp.fid('tenant') and source_type='synthetic_control_gap')>0,
  'reconcile: the only excluded ledger lines are the fixture''s deliberate control gap');
select ok(exists(select 1 from recon_metric where kind='cash_bank' and jsonb_array_length(data)>0),'reconcile: the AAL2 user sees cash controls');
select is((select count(*)::int from recon_metric,jsonb_array_elements(data) c join finance.cash_bank_accounts k on 'cash:'||k.id=c->>'id'
   join core.legal_entities e on e.id=k.legal_entity_id
   where kind='cash_bank' and c->>'currency_code'=e.currency_code and (c->>'gl_value')::numeric<>(select sum(l.base_debit-l.base_credit)
    from finance.journal_lines l join finance.journal_entries j on j.id=l.journal_entry_id where l.account_id=k.account_id)),0,
  'reconcile: every base-currency cash control shows the ledger balance of its account');
select is((select count(*)::int from recon_metric,jsonb_array_elements(data) c join finance.cash_bank_accounts k on 'cash:'||k.id=c->>'id'
   join core.legal_entities e on e.id=k.legal_entity_id
   where kind='cash_bank' and c->>'currency_code'<>e.currency_code and c->>'status'<>'currency_basis_invalid'),0,
  'reconcile: a foreign-currency control on a shared base-currency account is flagged, not shown as reconciled');
select ok(not exists(select 1 from recon_metric,jsonb_array_elements(data) c where kind='cash_bank'
   and c->>'status' in ('ambiguous_basis','currency_basis_invalid') and (c->>'difference_count')::int=0),
  'reconcile: a flagged cash control always reports its differences');
`;

async function openDatabase() {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  await db.exec(`alter table auth.users add column instance_id uuid, add column aud text, add column role text, add column updated_at timestamptz;
    alter table auth.sessions add column updated_at timestamptz;`);
  await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
  await allowLegacySelfServiceFixtures(db);
  await db.exec(tapStub);
  await db.exec(standIns);
  return { db, pending };
}

function stripFixture(sql) {
  return sql.replaceAll("\r\n", "\n").replace(/create extension if not exists pgtap[^;]*;/g, "").replace(/rollback;\s*$/, "");
}

const cases = [
  { label: "analytics: dashboard reconciles to receivables, ledger and cash", file: "wave3_remaining_receivables_installed_test.sql",
    extension: reconcile, themes: { reconcile: /^reconcile:/ }, minimum: { reconcile: 12 } },
  { label: "assurance: evidence upload, review, digest, holds and metrics", file: "assurance_installed_test.sql",
    themes: { storage: /^storage:/, review: /review/i, digest: /digest/i, holds: /hold/i, metrics: /^A11:/ },
    minimum: { storage: 5, review: 3, digest: 3, holds: 2, metrics: 2 } },
];

test("Phase 5 Assurance and Analytics reconciliation (installed + pending)", async t => {
  const { db, pending } = await openDatabase();
  const summary = [];
  try {
    for (const item of cases) {
      await t.test(item.label, async () => {
        let results;
        try {
          await db.exec(stripFixture(await readFile(new URL(item.file, import.meta.url), "utf8")));
          if (item.extension) await db.exec(item.extension);
          results = (await db.query("select ok, description, detail from public.tap_results order by n")).rows;
        } finally {
          await db.exec("rollback").catch(() => {});
          await db.exec("truncate public.tap_results");
        }
        const failed = results.filter(row => !row.ok);
        const themes = Object.fromEntries(Object.entries(item.themes)
          .map(([name, pattern]) => [name, results.filter(row => pattern.test(row.description ?? "")).length]));
        summary.push({ case: item.label, checks: results.length, failed: failed.length, themes });
        assert.deepEqual(failed, [], "every check passes");
        for (const [name, count] of Object.entries(item.minimum)) assert.ok(themes[name] >= count, name + " checks ran: " + themes[name]);
      });
    }
  } finally {
    await db.close();
    console.log(JSON.stringify({ slice: "assurance-analytics-reconciliation", pendingCandidates: pending.length, summary }));
  }
});
