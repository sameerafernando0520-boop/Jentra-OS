// Phase 5 "post once" suite for Projects, Service and Fixed assets
// (docs/development/next-release-plan.md). Reuses the fixtures of the generated
// Wave 4 installed suites, which drive expense, milestone, time and service
// billing, reimbursement evidence and asset capitalisation through the client
// commands as AAL2 users with independent approvals. Each fixture runs inside
// its own transaction; this suite then retries every posting command (it must
// replay), sends a new command for the same source (refused), tries to prepare
// the billed source again (refused) and to post the linked invoice directly
// (refused), and checks no retry or refusal added a journal.
//
// The database applies the tracked migrations and then every pending candidate,
// as the next hosted install would. The time and service billing fixtures post
// payroll, whose pay and reversal journals are dated after today: the pending
// sales_legal_entity_business_date candidate exempts installed payroll's own
// run, correction and correction-settlement journals on the dates payroll
// enforces, so every fixture runs with the candidate applied. The two payroll
// fixtures run on a second database that leaves out the uninstalled LK
// statutory payroll pair: it adds four payroll tables and two trigger guards
// that those fixtures' own payroll inventory checks do not expect (a separate
// finding, not a posting-date one). Synthetic data only; no hosted database,
// credentials or account is touched.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { tapStub } from "./wave4_tap_stub.mjs";

const helpers = `
reset role;
create temporary table slice_before as select count(*) n from finance.journal_entries where tenant_id=pg_temp.wid('tenant');
grant select on slice_before to authenticated;
create function pg_temp.slice_finance(p jsonb,v bigint) returns jsonb language sql as
 $$select api.projects_finance_command(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),gen_random_uuid(),gen_random_uuid(),now(),p,v)$$;
create function pg_temp.slice_reprepare(p_project uuid,p_kind text,p_product uuid) returns jsonb language sql security definer set search_path='' as $$
 select jsonb_build_object('action','billing_prepare','id',gen_random_uuid(),'project_id',p_project,'invoice_id',gen_random_uuid(),
  'document_date',(now() at time zone 'UTC')::date,'due_date',(now() at time zone 'UTC')::date+30,'exchange_rate_id',null,
  'reason','Second preparation of an already billed source','units',jsonb_agg(jsonb_build_object('unit_id',u.id,
  'source_version',u.source_version,'source_digest',u.source_digest,'product_id',p_product,'product_version',1,
  'tax_definition_id',null,'tax_version',null,'description','Already billed source')))
 from projects.billable_units u where u.project_id=p_project and u.source_kind=p_kind and u.status='billed' $$;
`;
const noNewJournal = label => `reset role;
select ok((select count(*) from finance.journal_entries where tenant_id=pg_temp.wid('tenant'))=(select n from slice_before),
 'post once: ${label}: retries and refused commands added no journal');`;

// Billing: the invoice posted once, its post command replays, and nothing posts it again.
const billing = ({ label, actor, project, batch, invoice, kind, product, replay }) => `${helpers}
select ok((select count(*) from finance.journal_entries where source_id=pg_temp.wid('${invoice}'))=1,'post once: ${label}: the invoice posted one journal');
select ok((select count(*) from finance.open_items where source_id=pg_temp.wid('${invoice}'))=1,'post once: ${label}: the invoice raised one receivable');
select ok((select count(*) from projects.billable_units where project_id=pg_temp.wid('${project}') and source_kind='${kind}' and status='billed')>0,
 'post once: ${label}: the source is billed');
create temporary table slice_versions as select (select version from projects.billing_batches where id=pg_temp.wid('${batch}')) batch_version,
 (select version from sales.sales_invoices where id=pg_temp.wid('${invoice}')) invoice_version;
grant select on slice_versions to authenticated;
select pg_temp.wactor('${actor}');set local role authenticated;
select lives_ok($q$${replay}$q$,'post once: ${label}: a retry of the billing post replays');
select throws_ok($q$select pg_temp.slice_finance(jsonb_build_object('action','billing_post','id',pg_temp.wid('${batch}'),
 'project_id',pg_temp.wid('${project}'),'invoice_version',(select invoice_version from slice_versions),'reason','Second post'),
 (select batch_version from slice_versions))$q$,'55000','PROJECT_BILLING_STATE_INVALID','post once: ${label}: a new billing post at the current versions is refused');
select throws_ok($q$select pg_temp.slice_finance(jsonb_build_object('action','billing_post','id',pg_temp.wid('${batch}'),
 'project_id',pg_temp.wid('${project}'),'invoice_version',3,'reason','Second post'),3)$q$,null,null,'post once: ${label}: a new billing post is refused');
select throws_ok($q$select pg_temp.slice_finance(pg_temp.slice_reprepare(pg_temp.wid('${project}'),'${kind}',pg_temp.wid('${product}')),0)$q$,
 '55000','PROJECT_BILLING_SOURCE_UNAVAILABLE','post once: ${label}: the billed source cannot be prepared again');
select throws_ok($q$select api.post_sales_invoice(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),gen_random_uuid(),
 gen_random_uuid(),now(),jsonb_build_object('id',pg_temp.wid('${invoice}')),(select invoice_version from slice_versions))$q$,'55000','DOCUMENT_NOT_APPROVED',
 'post once: ${label}: the invoice cannot be posted directly at its current version');
${noNewJournal(label)}`;

const expense = billing({ label: "expense billing", actor: "reviewer", project: "finance", batch: "pf.batch",
  invoice: "pf.invoice.batch", kind: "expense", product: "pf.product",
  replay: "select pg_temp.pfc(pg_temp.pfba('billing_post',3),3,'billing-post')" }) + `
select pg_temp.wactor('creator');set local role authenticated;
select throws_ok($q$select pg_temp.slice_finance(pg_temp.pfa('expense_post'),3)$q$,null,null,'post once: expense: a new post of the approved expense is refused');
${noNewJournal("expense post")}`;

const fixtures = [
  { file: "wave4_project_finance_installed_test.sql", label: "expense billing and reimbursement", minimum: 10, extension: expense },
  { file: "wave4_milestones_installed_test.sql", label: "milestone billing", minimum: 9,
    extension: billing({ label: "milestone billing", actor: "reviewer", project: "milestones", batch: "ml.batch.one",
      invoice: "ml.invoice.one", kind: "milestone", product: "pf.product",
      replay: "select pg_temp.mbc(pg_temp.mba('billing_post',3),3,'post')" }) },
  { file: "wave4_project_expense_evidence_integration_installed_test.sql", label: "reimbursement evidence", minimum: 0, extension: "" },
  { file: "wave4_expense_evidence_installed_test.sql", label: "expense evidence", minimum: 0, extension: "" },
  { file: "wave4_assets_installed_test.sql", label: "asset capitalisation", minimum: 4, extension: `reset role;
create temporary table slice_before as select count(*) n from finance.journal_entries where tenant_id=pg_temp.wid('tenant');
create temporary table slice_asset as select p.digest, r.version from assets.proposals p join assets.register r on r.id=p.asset_id
 where p.id=pg_temp.wid('asset.proposal.a');
grant select on slice_before, slice_asset to authenticated;
select ok((select count(*) from assets.effects where asset_id=pg_temp.wid('asset.a') and kind='capitalize')=1,'post once: assets: one capitalisation effect');
select pg_temp.wactor('creator');set local role authenticated;
select throws_ok($q$select api.assets_command(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),gen_random_uuid(),gen_random_uuid(),now(),
 jsonb_build_object('action','post','id',pg_temp.wid('asset.a'),'proposal_id',pg_temp.wid('asset.proposal.a'),'digest',(select digest from slice_asset),
 'reason','Second capitalisation'),(select version from slice_asset))$q$,null,null,'post once: assets: the capitalised proposal cannot post again');
select throws_ok($q$set constraints all deferred;select pg_temp.acmd(pg_temp.aopening('slice')||'{"source_reference":"synthetic-a"}',0,'slice.opening')$q$,
 null,'ASSET_SOURCE_ALREADY_OWNED','post once: assets: the source evidence cannot be capitalised twice');
${noNewJournal("assets")}` },
  { file: "wave4_project_billed_payroll_impacts_installed_test.sql", label: "time billing", payroll: true, minimum: 9,
    extension: billing({ label: "time billing", actor: "reviewer", project: "direct.project", batch: "pb.batch.replacement",
      invoice: "pb.invoice.replacement", kind: "time", product: "pb.product",
      replay: "select pg_temp.pbc(pg_temp.pb_action('billing_post','replacement',3),3,'replacement.post')" }) },
  { file: "wave4_service_payroll_impacts_installed_test.sql", label: "service billing", payroll: true, minimum: 9,
    extension: billing({ label: "service billing", actor: "reviewer", project: "sb.project", batch: "sb.batch",
      invoice: "sb.invoice", kind: "service", product: "sb.product",
      replay: "select pg_temp.sbf(pg_temp.sb_action('billing_post',3),3,'sb.post')" }) },
];

async function openDatabase(excluded = []) {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  // The generated fixtures write more of Auth than the shared stand-ins have.
  await db.exec(`alter table auth.users add column instance_id uuid, add column aud text, add column role text, add column updated_at timestamptz;
    alter table auth.sessions add column updated_at timestamptz;`);
  await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.filter(name => !excluded.includes(name)).map(name => [name, candidates])]);
  await allowLegacySelfServiceFixtures(db);
  await db.exec(tapStub);
  return { db, pending };
}

// Runs a fixture and the extension in one transaction, then rolls back; returns the TAP results.
async function runFixture(db, file, extension) {
  const sql = (await readFile(new URL(file, import.meta.url), "utf8")).replaceAll("\r\n", "\n")
    .replace(/create extension if not exists pgtap[^;]*;/g, "").replace(/rollback;\s*$/, "");
  try {
    await db.exec(sql);
    if (extension) await db.exec(extension);
    return (await db.query("select ok, description, detail from public.tap_results order by n")).rows;
  } finally {
    await db.exec("rollback").catch(() => {});
    await db.exec("truncate public.tap_results");
  }
}

// Still under professional review; they change payroll's own inventory, not its dates.
const lkStatutoryPayroll = ["20261120090000_lk_statutory_payroll.sql", "20261120100000_lk_statutory_returns.sql"];

test("Phase 5 Projects, Service and Fixed assets post once", async t => {
  const summary = [];
  for (const payroll of [false, true]) {
    const excluded = payroll ? lkStatutoryPayroll : [];
    const { db, pending } = await openDatabase(excluded);
    try {
      assert.ok(pending.includes("20261105100000_sales_legal_entity_business_date.sql"), "the business-date candidate is applied");
      for (const name of excluded) assert.ok(pending.includes(name), name + " is still pending");
      for (const fixture of fixtures.filter(item => Boolean(item.payroll) === payroll)) {
        await t.test(fixture.label + (payroll ? " (installed + pending, without LK statutory payroll)" : " (installed + pending)"), async () => {
          const results = await runFixture(db, fixture.file, fixture.extension);
          const failed = results.filter(row => !row.ok);
          const own = results.filter(row => row.description?.startsWith("post once:"));
          summary.push({ fixture: fixture.label, excluded, checks: results.length, postOnce: own.length, failed: failed.length });
          assert.deepEqual(failed, [], "every fixture and post-once check passes");
          assert.ok(own.length >= fixture.minimum, "post-once checks ran: " + own.length);
        });
      }
    } finally {
      await db.close();
    }
  }
  console.log(JSON.stringify({ slice: "projects-service-assets-post-once", summary }));
});
