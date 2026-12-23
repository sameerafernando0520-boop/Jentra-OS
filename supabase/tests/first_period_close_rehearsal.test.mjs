// Phase 5, Finance and tax (docs/development/next-release-plan.md): a first
// period close rehearsed on synthetic data, on the installed state with every
// pending candidate applied.
//
// The installed read-plans fixture runs first and unchanged. Among other things
// it covers:
// - soft lock;
// - an exchange revaluation at the closing rate, a replacement run and a linked
//   reversal;
// - a hard close that is blocked and lists its exceptions (including
//   FX_REVALUATION_REQUIRED);
// - a clean hard close;
// - a reopen that needs recent MFA and an independent approver;
// - trial balance, P&L and balance sheet snapshots that later postings cannot
//   rewrite.
// CI runs that fixture only through supabase test db, on the migrations alone.
//
// The rehearsal then takes the fixture's report entity, which holds posted July
// and August activity and has never closed a period, through its first close
// with the period commands:
// 1. Configure its controls and soft lock July. An ordinary posting is refused.
// 2. The first hard close attempt is blocked and lists the real open work:
//    July cash movements with no bank statement or match, and a July-only
//    account with no cash-flow classification.
// 3. Resolve each through its command: a dated cash-flow mapping, a July
//    statement import and one match per movement. Matches are dated in the
//    first open day of August, because a soft-locked month refuses dated
//    bank postings, and the close counts the match claim whatever its date.
// 4. Hard close July, with no exceptions.
// 5. Freeze a July trial balance and reconcile its totals to the ledger.
// 6. Reopen through a request and an independent approval. The requester cannot
//    approve their own request.
// 7. Post a late non-cash July adjustment while open, then close again. The
//    frozen snapshot is unchanged and a new one differs by exactly the
//    adjustment.
// The VAT, SSCL and WHT schedules, the LK statutory payroll pair and the opening
// balance import with real company data stay owner-gated and are not applied
// or rehearsed here.
//
// The fixture runs on the pgTAP stand-in (wave4_tap_stub.mjs) plus the
// stand-ins below. Synthetic data only; no hosted database or account is touched.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { timePilotRead } from "./pilot_timings.mjs";
import { tapStub } from "./wave4_tap_stub.mjs";

const standIns = `
create function extensions.has_function(p_schema name, p_function name, p_args text[], p_description text) returns text
language sql as $$ select extensions.ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname=p_schema and p.proname=p_function
  and array(select format_type(t,null) from unnest(p.proargtypes) t)=p_args), p_description) $$;
create function extensions.has_function(p_schema name, p_function name, p_description text) returns text
language sql as $$ select extensions.ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  where n.nspname=p_schema and p.proname=p_function), p_description) $$;
create function extensions.has_table(p_schema name, p_table name, p_description text) returns text
language sql as $$ select extensions.ok(to_regclass(format('%I.%I',p_schema,p_table)) is not null, p_description) $$;
create function extensions.has_index(p_schema name, p_table name, p_index name, p_description text) returns text
language sql as $$ select extensions.ok(exists(select 1 from pg_indexes
  where schemaname=p_schema and tablename=p_table and indexname=p_index), p_description) $$;
create function extensions.function_lang_is(p_schema name, p_function name, p_lang name, p_description text) returns text
language sql as $$ select extensions.ok(exists(select 1 from pg_proc p join pg_namespace n on n.oid=p.pronamespace
  join pg_language l on l.oid=p.prolang where n.nspname=p_schema and p.proname=p_function and l.lanname=p_lang), p_description) $$;
create function extensions.cmp_ok(p_have anyelement, p_op text, p_want anyelement, p_description text default null) returns text
language plpgsql as $$ declare r boolean; begin
  execute format('select $1 %s $2', p_op) into r using p_have, p_want;
  return extensions.ok(coalesce(r,false), p_description); end $$;`;

// The fixture may take more than 60 seconds under load. Issue synthetic AMR
// evidence relative to the same transaction time as core.session_has_mfa().
// Preserve age_seconds, role and assurance-level negative cases.
const fixtureClock = "extract(epoch from clock_timestamp())::bigint-age_seconds";

// The pending settlement candidate refuses future dates by the company's date.
// "Tomorrow" in UTC is already today in Colombo between midnight and 05:30.
const fixtureTomorrow = "pg_temp.proposal('future-payment','50')||jsonb_build_object('document_date',((clock_timestamp() at time zone 'UTC')::date+1)::text)";
const companyTomorrow = fixtureTomorrow.replace("(clock_timestamp() at time zone 'UTC')::date",
  "core.legal_entity_business_date(pg_temp.fid('tenant'),pg_temp.fid('entity'),clock_timestamp())");

// Runs after the fixture, in its transaction and with its helpers.
const rehearsal = `
reset role;
-- The fixture switches constraints to immediate part way; journals post with the balance check deferred, as in production.
set constraints all deferred;
select pg_temp.actor('creator');
-- Close controls, configured as for the fixture's clean close.
insert into finance.accounts(id,tenant_id,legal_entity_id,code,name,account_type,normal_balance,created_by,updated_by)
select pg_temp.fid('first.'||x),pg_temp.fid('tenant'),pg_temp.fid('report.entity'),'FIRST-'||upper(x),x||' control',
 case when x in('payable','grni') then 'liability' when x='variance' then 'expense' else 'asset' end,
 case when x in('payable','grni') then 'credit' else 'debit' end,pg_temp.fid('creator'),pg_temp.fid('creator')
from unnest(array['receivable','payable','input_tax','variance','grni'])x;
insert into finance.posting_mappings(tenant_id,legal_entity_id,purpose,account_id,created_by,updated_by)
values(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),'receivable_control',pg_temp.fid('first.receivable'),
 pg_temp.fid('creator'),pg_temp.fid('creator'));
insert into procurement.supplier_bill_controls(tenant_id,legal_entity_id,payable_account_id,input_tax_account_id,variance_account_id,updated_by)
values(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('first.payable'),pg_temp.fid('first.input_tax'),
 pg_temp.fid('first.variance'),pg_temp.fid('creator'));
insert into procurement.receipt_controls(tenant_id,legal_entity_id,grni_account_id,expense_account_id,updated_by)
values(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('first.grni'),pg_temp.fid('first.variance'),pg_temp.fid('creator'));
create function pg_temp.first_period(a text,n text,extra jsonb default '{}') returns jsonb language sql as $$
 select api.period_governance_command(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('report.branch'),
  pg_temp.fid(n),pg_temp.fid(n),'2026-09-25T00:00:00Z',
  jsonb_build_object('action',a,'id',pg_temp.fid(n),'period_id',pg_temp.fid('report.july'),'reason','First close rehearsal')||extra,
  (select version from finance.fiscal_periods where id=pg_temp.fid('report.july')))$$;
create function pg_temp.first_trial(n text) returns jsonb language sql as $$
 select api.generate_financial_statement(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('report.branch'),
  pg_temp.fid(n||'.command'),pg_temp.fid(n||'.key'),'2026-09-25T00:00:00Z',
  jsonb_build_object('id',pg_temp.fid(n),'kind','trial_balance','period_id',pg_temp.fid('report.july'),'as_of','2026-07-31'),0)$$;
create function pg_temp.july_ledger(side text) returns text language sql as $$
 select sum(case side when 'debit' then l.base_debit else l.base_credit end)::text from finance.journal_lines l
 join finance.journal_entries j on j.id=l.journal_entry_id where j.tenant_id=pg_temp.fid('tenant')
 and j.legal_entity_id=pg_temp.fid('report.entity') and j.posting_date between '2026-07-01' and '2026-07-31'$$;
create temporary table first_close(name text primary key,response jsonb);

select pg_temp.period_actor('creator');
select is((select state from finance.fiscal_periods where id=pg_temp.fid('report.july')),'open','first close: July starts open');
insert into first_close values('soft',pg_temp.first_period('soft_lock','first.soft'));
select is((select state from finance.fiscal_periods where id=pg_temp.fid('report.july')),'soft_locked','first close: July soft locks');
select throws_ok($$select pg_temp.report_post('first.soft.post','2026-07-20','cash','revenue',1)$$,'55000','PERIOD_CLOSED',
 'first close: soft lock refuses an ordinary July posting');
-- The first attempt finds the real open work: cash movements with no bank evidence and an unmapped cash-flow account.
insert into first_close values('blocked',pg_temp.first_period('hard_lock','first.blocked'));
select is((select response#>>'{entity,status}' from first_close where name='blocked'),'blocked',
 'first close: the first hard close attempt is blocked, not forced');
select is((select string_agg(x->>'code',',' order by x->>'code') from first_close,jsonb_array_elements(response#>'{entity,exceptions}') x
 where name='blocked'),'CASH_CONTROL_BLOCKED,CASH_FLOW_UNMAPPED,UNMATCHED_BANK_JOURNALS',
 'first close: the blocked attempt lists missing bank coverage, an unmapped cash-flow account and unmatched bank journals');
select is((select state from finance.fiscal_periods where id=pg_temp.fid('report.july')),'soft_locked',
 'first close: a blocked attempt leaves July soft locked');

-- Resolve each exception through its command.
reset role;
insert into core.role_permissions(tenant_id,role_id,permission_code)
select pg_temp.fid('tenant'),pg_temp.fid('creator.role'),p from unnest(array['finance.bank.import','finance.bank.reconcile','finance.view'])p
on conflict do nothing;
select pg_temp.period_actor('creator');
select api.configure_cash_flow_mapping(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('report.branch'),
 pg_temp.fid('first.cashflow.command'),pg_temp.fid('first.cashflow.key'),'2026-09-25T00:00:00Z',
 jsonb_build_object('id',pg_temp.fid('first.cashflow'),'account_id',pg_temp.fid('report.july_asset'),'category','working_capital',
  'effective_date','2026-07-01','reason','Classify the July-only asset from its first use'),
 (select max(version) from finance.cash_flow_mapping_events where account_id=pg_temp.fid('report.july_asset')));
create function pg_temp.first_bank(n text,p jsonb) returns jsonb language sql as $$
 select api.bank_reconciliation_command(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('report.branch'),
  pg_temp.fid(n),pg_temp.fid(n),'2026-09-25T00:00:00Z',p||jsonb_build_object('id',pg_temp.fid(n),'bank_id',pg_temp.fid('report.bank')),0)$$;
create temporary table first_cash as
 select l.id line_id,j.posting_date,(l.base_debit-l.base_credit) amount,row_number() over(order by j.posting_date,l.id) n
 from finance.journal_lines l join finance.journal_entries j on j.id=l.journal_entry_id
 where j.tenant_id=pg_temp.fid('tenant') and l.account_id=pg_temp.fid('report.cash') and j.posting_date between '2026-07-01' and '2026-07-31';
select is((select count(*)::int from first_cash),4,'first close: July has four bank movements to evidence');
insert into first_close values('statement',pg_temp.first_bank('first.statement',jsonb_build_object('action','import',
 'identity','FIRST-CLOSE-JULY','start_date','2026-07-01','end_date','2026-07-31','opening','0',
 'closing',(select sum(amount)::text from first_cash),
 'lines',(select jsonb_agg(jsonb_build_object('date',posting_date,'reference','FIRST-'||n,'description','July movement '||n,
  'amount',amount::text) order by n) from first_cash))));
select ok((select response ? 'entity' from first_close where name='statement'),'first close: the July bank statement imports');
select pg_temp.first_bank('first.match.'||c.n,jsonb_build_object('action','match','posting_date','2026-08-01',
 'reason','First close bank match','statement_line_ids',jsonb_build_array(s.id),'journal_line_ids',jsonb_build_array(c.line_id)))
from first_cash c join finance.bank_statement_lines s on s.statement_id=(select (response#>>'{entity,id}')::uuid from first_close where name='statement')
 and s.reference='FIRST-'||c.n order by c.n;
select is((select count(*)::int from finance.bank_statement_lines s where s.statement_id=pg_temp.fid('first.statement')
 and exists(select 1 from finance.bank_matches m where m.tenant_id=s.tenant_id and s.id=any(m.statement_line_ids))),4,
 'first close: every July statement line is matched to its journal');

select pg_temp.period_actor('creator');
insert into first_close values('hard',pg_temp.first_period('hard_lock','first.hard'));
select is((select response#>>'{entity,status}' from first_close where name='hard'),'hard_locked','first close: July hard closes once resolved');
select is((select exceptions from finance.period_events where id=pg_temp.fid('first.hard')),'[]'::jsonb,
 'first close: the hard close records no exceptions');
select throws_ok($$select pg_temp.report_post('first.hard.post','2026-07-20','cash','revenue',1)$$,'55000','PERIOD_CLOSED',
 'first close: hard close refuses an ordinary July posting');

insert into first_close values('trial',pg_temp.first_trial('first.trial'));
insert into first_close select 'trial.summary',summary from finance.financial_reports where id=pg_temp.fid('first.trial');
select is((select response#>>'{entity,period_debit}' from first_close where name='trial'),pg_temp.july_ledger('debit'),
 'first close: the July trial balance debits equal the July ledger');
select is((select response#>>'{entity,period_credit}' from first_close where name='trial'),pg_temp.july_ledger('credit'),
 'first close: the July trial balance credits equal the July ledger');
select is((select response#>>'{entity,difference}' from first_close where name='trial'),'0.000000',
 'first close: the July trial balance balances');
select is(pg_temp.first_trial('first.trial'),(select response from first_close where name='trial'),
 'first close: a statement retry returns the frozen snapshot');

select pg_temp.period_actor('creator');
insert into first_close values('reopen.request',pg_temp.first_period('request_reopen','first.reopen.request'));
select is((select response#>>'{entity,status}' from first_close where name='reopen.request'),'pending_approval',
 'first close: a reopen starts as a request');
select throws_ok($$select pg_temp.first_period('approve_reopen','first.reopen.self',
 jsonb_build_object('request_id',pg_temp.fid('first.reopen.request')))$$,'42501','PERIOD_REOPEN_APPROVAL_INVALID',
 'first close: the requester cannot approve their own reopen');
select pg_temp.period_actor('approver');
insert into first_close values('reopen',pg_temp.first_period('approve_reopen','first.reopen',
 jsonb_build_object('request_id',pg_temp.fid('first.reopen.request'))));
select is((select state from finance.fiscal_periods where id=pg_temp.fid('report.july')),'open',
 'first close: an independent approval reopens July');
-- A non-cash reclassification, so the July bank evidence stays complete.
select lives_ok($$select pg_temp.report_post('first.late','2026-07-25','expense','revenue',5)$$,
 'first close: a late July adjustment posts while reopened');

select pg_temp.period_actor('creator');
insert into first_close values('soft.again',pg_temp.first_period('soft_lock','first.soft.again'));
insert into first_close values('hard.again',pg_temp.first_period('hard_lock','first.hard.again'));
select is((select response#>>'{entity,status}' from first_close where name='hard.again'),'hard_locked',
 'first close: July closes again after the adjustment');
select is((select count(*)::int from finance.period_events where period_id=pg_temp.fid('report.july') and action='hard_lock'),2,
 'first close: both hard closes stay in the period history');
select is((select r.requested_by<>ev.actor_id from finance.period_events ev join finance.period_reopen_requests r
 on r.id=ev.reopen_request_id where ev.id=pg_temp.fid('first.reopen')),true,
 'first close: the reopen event keeps a distinct requester and approver');
select is(pg_temp.first_trial('first.trial'),(select response from first_close where name='trial'),
 'first close: the frozen July snapshot is unchanged after the reopen and adjustment');
select is((select summary from finance.financial_reports where id=pg_temp.fid('first.trial')),
 (select response from first_close where name='trial.summary'),'first close: the frozen July evidence is unchanged');
insert into first_close values('trial.after',pg_temp.first_trial('first.trial.after'));
select is((select response#>>'{entity,period_debit}' from first_close where name='trial.after'),pg_temp.july_ledger('debit'),
 'first close: a new July snapshot includes the adjustment and equals the ledger');
select is((select ((response#>>'{entity,period_debit}')::numeric) from first_close where name='trial.after')
 -(select ((response#>>'{entity,period_debit}')::numeric) from first_close where name='trial'),5::numeric,
 'first close: the new snapshot differs from the frozen one by exactly the adjustment');
select is((select response#>>'{entity,difference}' from first_close where name='trial.after'),'0.000000',
 'first close: the new July trial balance balances');
select is((select count(*)::int from (select j.id from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id=j.id
 where j.tenant_id=pg_temp.fid('tenant') and j.legal_entity_id=pg_temp.fid('report.entity') group by j.id
 having sum(l.base_debit)<>sum(l.base_credit)) d),0,'first close: every journal of the entity balances');
`;

test("Phase 5 first period close rehearsal (installed + pending)", async t => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  await db.exec(`alter table auth.users add column instance_id uuid, add column aud text, add column role text, add column updated_at timestamptz;
    alter table auth.sessions add column updated_at timestamptz;`);
  const owner = ["20261215090000_lk_statutory_payroll.sql", "20261215091000_lk_statutory_returns.sql",
    "20261215092000_lk_vat_workpaper.sql", "20261215093000_lk_sscl_workpaper.sql", "20261215094000_lk_wht_schedule.sql"];
  // Owner-gated candidates are listed, not judged; the rehearsal runs on the same state as every other slice.
  const applied = pending;
  await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...applied.map(name => [name, candidates])]);
  await allowLegacySelfServiceFixtures(db);
  await db.exec(tapStub);
  await db.exec(standIns);
  let results;
  try {
    const fixture = (await readFile(new URL("wave3_representative_read_plans_installed_test.sql", import.meta.url), "utf8"))
      .replaceAll("\r\n", "\n").replace(/create extension if not exists pgtap[^;]*;/g, "").replace(/rollback;\s*$/, "");
    assert.ok(fixture.includes(fixtureClock));
    assert.ok(fixture.includes(fixtureTomorrow));
    await db.exec(fixture.replace(fixtureClock, "extract(epoch from now())::bigint-age_seconds")
      .replace(fixtureTomorrow, () => companyTomorrow));
    await checkCompanyComparison(db,fixture);
    await db.exec(rehearsal);
    results = (await db.query("select ok, description, detail from public.tap_results order by n")).rows;
  } finally {
    await db.exec("rollback").catch(() => {});
    await db.close();
  }
  const failed = results.filter(row => !row.ok);
  const own = results.filter(row => row.description?.startsWith("first close:"));
  const themes = Object.fromEntries(Object.entries({ fx: /\bFX\b/, close: /close|lock/i, reopen: /reopen/i, report: /report|trial balance|balance sheet|P&L/i })
    .map(([name, pattern]) => [name, results.filter(row => pattern.test(row.description ?? "")).length]));
  console.log(JSON.stringify({ slice: "first-period-close", pendingCandidates: applied.length,
    ownerGatedPresent: owner.filter(name => applied.includes(name)), checks: results.length, rehearsal: own.length,
    failed: failed.length, themes }));
  assert.deepEqual(failed, [], "every check passes");
  assert.ok(own.length >= 24, "rehearsal checks ran: " + own.length);
  for (const [name, count] of Object.entries(themes)) assert.ok(count > 0, name + " checks ran");
});

async function checkCompanyComparison(db,fixture) {
  await db.exec(`reset role; savepoint comparison;
    select pg_temp.actor('creator');
    delete from core.role_permissions where role_id=pg_temp.fid('creator.role')
      and permission_code like 'finance.payments.%';
    set local role authenticated`);
  const call = async (expression) => (await db.query('select ' + expression + ' as result')).rows[0].result;
  const list = await call("api.workspace_locations(pg_temp.fid('tenant'),null)");
  const branches = await call("api.workspace_locations(pg_temp.fid('tenant'),pg_temp.fid('report.entity'))");
  assert.ok(list.some(company => company.code === 'RPT'));
  assert.ok(branches.length >= 2);
  const scope = await call("api.workspace_access(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('report.branch'))");
  assert.match(scope.business_date, /^\d{4}-\d{2}-\d{2}$/);
  assert.ok(scope.permissions.includes('finance.view'));
  assert.ok(!scope.permissions.includes('finance.payments.manage'));
  const compare = (date) => call(`api.compare_company_reports(pg_temp.fid('tenant'),'${date}',
    array[pg_temp.fid('report.entity'),pg_temp.fid('entity'),pg_temp.fid('report.entity')])`);
  const rows = await compare('2026-08-31');
  assert.equal(rows.length, 2);
  assert.deepEqual(['revenue','expenses','net_profit'].map(k => Number(rows[0].statement[k])), [50,20,30]);
  assert.equal(rows[0].balances, null);
  assert.equal(rows[1].statement, null);
  assert.equal((await compare('2026-08-30'))[0].statement, null);
  // Reuse the fixture's journal and chart setup for a distinct USD company
  // with an identically named branch and a shorter August reporting period.
  const start = fixture.lastIndexOf("insert into core.legal_entities",fixture.indexOf("values(pg_temp.fid('report.entity')"));
  const end = fixture.indexOf("insert into procurement_responses values('report.trial'",start);
  assert.ok(start >= 0 && end > start && end - start < 5000);
  const second = fixture.slice(start,end)
    .replaceAll("'report.", "'second.")
    .replaceAll('pg_temp.report_', 'pg_temp.second_')
    .replaceAll("'RPT'", "'USD2'")
    .replaceAll("'RPT-'", "'USD2-'")
    .replaceAll("'LKR'", "'USD'")
    .replace("'Report Fixture Entity'", "'Demo Services'")
    .replace("'2026-08-01'", "'2026-08-02'")
    .replace("'cash','revenue',50", "'cash','revenue',75");
  await db.exec("reset role; set constraints all deferred;" + second +
    "set local role authenticated; select pg_temp.second_call('second.pnl','profit_loss');");
  const compareBoth = () => call(`api.compare_company_reports(pg_temp.fid('tenant'),'2026-08-31',
    array[pg_temp.fid('report.entity'),pg_temp.fid('second.entity')])`);
  const both = await compareBoth();
  assert.deepEqual(both.map(r=>[r.statement.base_currency_code, r.statement.period_start, Number(r.statement.net_profit)]),
    [['LKR','2026-08-01',30],['USD','2026-08-02',55]]);
  const readAccounts = () => call(`api.financial_statement_page(pg_temp.fid('tenant'),pg_temp.fid('second.entity'),
    pg_temp.fid('second.branch'),pg_temp.fid('second.pnl'),'accounts',0)`);
  const page = await readAccounts();
  assert.deepEqual(both[1].statement,page.summary);
  await timePilotRead("reports.twoCompanies", compareBoth);
  await timePilotRead("reports.sourceAccounts", readAccounts);
  await db.exec(`reset role; insert into core.role_permissions(tenant_id,role_id,permission_code)
    values(pg_temp.fid('tenant'),pg_temp.fid('creator.role'),'finance.balances.view');
    set local role authenticated`);
  assert.ok(Array.isArray((await compare('2026-08-31'))[1].balances));
  await timePilotRead("reports.twoCompaniesWithBalances", compareBoth);
  await db.exec(`reset role; delete from core.role_assignments where role_id=pg_temp.fid('creator.role')
    and legal_entity_id=pg_temp.fid('report.entity') and branch_id is null;
    insert into core.role_assignments(tenant_id,membership_id,role_id,legal_entity_id,branch_id,created_by)
      values(pg_temp.fid('tenant'),pg_temp.fid('creator.membership'),pg_temp.fid('creator.role'),
        pg_temp.fid('report.entity'),pg_temp.fid('report.branch'),pg_temp.fid('creator'));
    set local role authenticated`);
  // The fixture has a separate tenant-wide file role. This keeps both branches
  // visible, but it must not widen the branch-only finance assignment.
  const limited = await call("api.workspace_access(pg_temp.fid('tenant'),pg_temp.fid('report.entity'),pg_temp.fid('budget.other.branch'))");
  assert.ok(!limited.permissions.includes('finance.view'));
  assert.ok(scope.revision && scope.revision !== limited.revision);
  await db.exec(`reset role; delete from core.role_assignments where role_id=pg_temp.fid('operational.files.role');
    set local role authenticated`);
  assert.equal((await call("api.workspace_locations(pg_temp.fid('tenant'),pg_temp.fid('report.entity'))")).length, 1);
  await assert.rejects(compare('2026-08-31'), {code:'42501'});
  await db.exec('rollback to comparison');
}
