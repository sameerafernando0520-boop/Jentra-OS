// Phase 5 HR and Payroll join suite (docs/development/next-release-plan.md).
// Leave -> attendance -> payroll run -> payslip -> Employee notification ->
// settlement -> bank statement import -> bank reconciliation, on the installed
// Wave 4 tables, driven through the client commands as AAL2 users with
// independent approvals. The setup (tenant, actors, employee, calendar,
// accounts, payroll helpers) is the first part of the generated installed
// payroll fixture; the join steps below replace its own run. The installed
// payroll and payroll correction fixtures then run whole, for reversals and
// corrections, with a post-once check on every correction journal.
//
// Each case runs twice: once on the tracked migrations with every pending
// candidate except the LK statutory payroll pair, and once with that pair
// applied too. EPF, ETF and APIT figures are not judged here (they wait for
// professional review); the suite checks only that each source posts once and
// that payroll, the ledger and the bank reconcile. Synthetic data only; no
// hosted database, credentials or account is touched.
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { tapStub } from "./wave4_tap_stub.mjs";

const lkStatutoryPayroll = ["20261215090000_lk_statutory_payroll.sql", "20261215091000_lk_statutory_returns.sql"];

const ids = "pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch')";
const key = k => `pg_temp.wid('${k}'),pg_temp.wid('${k}'),now()`;

// Runs after the payroll fixture's setup, as its owner.
const join = `
reset role;
-- The employee's own login: self view and own payslips only.
insert into core.role_permissions(tenant_id,role_id,permission_code)
select pg_temp.wid('tenant'),pg_temp.wid('reader.role'),c from unnest(array['people.self.view','people.payroll.payslip.self']) c;
-- Bank import and reconciliation sit with the reviewer, not the payroll preparer.
insert into billing.plan_entitlements(plan_code,entitlement_code,enabled) values('w4_integrated_rollback','module.finance',true)
 on conflict (plan_code,entitlement_code) do update set enabled=true;
insert into core.role_permissions(tenant_id,role_id,permission_code)
select pg_temp.wid('tenant'),pg_temp.wid('reviewer.role'),p.code from core.permissions p
where p.code in ('finance.view','finance.bank.import','finance.bank.reconcile')
on conflict do nothing;
create temporary table join_responses(name text primary key,response jsonb);
grant select,insert on join_responses to authenticated;
alter function pg_temp.run_action(text,text) security definer;
create function pg_temp.join_balance() returns bigint language sql security definer as $$
 select (api.people_leave_balance(${ids},pg_temp.wid('employee'),pg_temp.wid('JOINLEAVE'),pg_temp.wdate())->>'account_version')::bigint $$;
create function pg_temp.notices(p_destination text) returns bigint language sql security definer as $$
 select count(*) from employee_self.notification_events ev join workflow.notifications n on n.id=ev.notification_id
 where ev.tenant_id=pg_temp.wid('tenant') and ev.employee_id=pg_temp.wid('employee') and ev.destination=p_destination
  and n.recipient_id=pg_temp.wid('reader') and n.notification_type='people.employee.'||p_destination $$;
create function pg_temp.journals(p_source text) returns bigint language sql security definer as $$
 select count(*) from finance.journal_entries where tenant_id=pg_temp.wid('tenant') and source_type=p_source $$;

-- 1. The employee accepts an account link, so HR outcomes reach the Employee app.
select pg_temp.wactor('creator');set local role authenticated;
select api.people_hr_command(${ids},${key("join.policy.cmd")},
 jsonb_build_object('action','policy_create','id',pg_temp.wid('join.policy'),'purpose','Synthetic join account-link fixture'),0);
select api.people_hr_command(${ids},${key("join.link.cmd")},
 jsonb_build_object('action','link_initiate','id',pg_temp.wid('join.link'),'employee_id',pg_temp.wid('employee'),
 'membership_id',pg_temp.wid('reader.membership'),'user_id',pg_temp.wid('reader')),0);
reset role;select pg_temp.wactor('reader');set local role authenticated;
select api.people_hr_command(${ids},${key("join.link.accept")},
 jsonb_build_object('action','link_accept','id',pg_temp.wid('join.link'),'employee_id',pg_temp.wid('employee')),1);

-- 2. Payroll rules (synthetic; no statutory figure is judged).
reset role;select pg_temp.wactor('creator');set local role authenticated;
select pg_temp.pc(jsonb_build_object('action','settings','id',pg_temp.wid('settings'),'net_account_id',pg_temp.wid('pay.net'),'reason','Synthetic control'),0,'join.settings');
select pg_temp.pc(pg_temp.publish('BASE','earning','1000','wages',null),0,'join.base');
select pg_temp.pc(pg_temp.publish('DEDUCT','deduction','0',null,'deduct','earnings_ratio',1,10),0,'join.deduct');
select pg_temp.pc(pg_temp.publish('EMPLOYER','employer_cost','0','employer','employer_control','earnings_ratio',3,100),0,'join.employer');
select pg_temp.pc(jsonb_build_object('action','assign','id',pg_temp.wid('join.assign.'||x),'employee_id',pg_temp.wid('employee'),
 'component_id',pg_temp.wid('component.'||x),'start_date',pg_temp.wdate()-10,'end_date_exclusive',pg_temp.wdate()+400,'reason','Synthetic assignment'),0,'join.assign.'||x)
from unnest(array['BASE','DEDUCT','EMPLOYER']) x;

-- 3. Leave: policy, accrual, request, independent approval.
select api.people_leave_policy_command(${ids},${key("join.leave.policy")},jsonb_build_object('action','create','id',pg_temp.wid('JOINLEAVE'),
 'version_id',pg_temp.wid('JOINLEAVE.v1'),'code','JOINLEAVE','name','Synthetic leave','start_date',pg_temp.wdate()-10,'end_date_exclusive',pg_temp.wdate()+400,
 'unit','hours','day_seconds',28800,'accrual_frequency','monthly','accrual_seconds',28800,'carry_cap_seconds',57600,'expiry_days',365,
 'eligible_types',jsonb_build_array('permanent'),'allow_unpaid',false,'reason','Synthetic policy fixture'),0);
select api.people_leave_grant_command(${ids},${key("join.leave.accrual")},jsonb_build_object('action','accrue','id',pg_temp.wid('join.accrual'),
 'employee_id',pg_temp.wid('employee'),'policy_version_id',pg_temp.wid('JOINLEAVE.v1'),
 'period_start',date_trunc('month',pg_temp.wdate()::timestamp)::date,'reason','Synthetic monthly accrual'),0);
create function pg_temp.leave_request() returns jsonb language sql as $$
 select jsonb_build_object('action','create','id',pg_temp.wid('join.leave'),'employee_id',pg_temp.wid('employee'),
  'policy_version_id',pg_temp.wid('JOINLEAVE.v1'),'calendar_version_id',pg_temp.wid('calendar-version'),
  'start_local',to_char(pg_temp.wdate()::timestamp+interval '9 hours','YYYY-MM-DD"T"HH24:MI:SS'),'start_offset_seconds',19800,
  'end_local',to_char(pg_temp.wdate()::timestamp+interval '17 hours','YYYY-MM-DD"T"HH24:MI:SS'),'end_offset_seconds',19800,
  'reason','Synthetic join leave') $$;
create function pg_temp.leave_state(p_action text,p_balance bigint default null) returns jsonb language sql as $$
 select jsonb_build_object('action',p_action,'id',pg_temp.wid('join.leave'),'employee_id',pg_temp.wid('employee'),'reason','Synthetic decision')
  ||case when p_balance is null then '{}'::jsonb else jsonb_build_object('balance_version',p_balance) end $$;
select api.people_leave_request_command(${ids},${key("join.leave.create")},pg_temp.leave_request(),0);
select api.people_leave_request_command(${ids},${key("join.leave.submit")},pg_temp.leave_state('submit'),1);
select throws_ok($q$select api.people_leave_request_command(${ids},${key("join.leave.self")},pg_temp.leave_state('approve',pg_temp.join_balance()),2)$q$,
 '55000','LEAVE_INDEPENDENT_DECISION_REQUIRED','join: leave author cannot approve');
reset role;select pg_temp.wactor('reviewer');set local role authenticated;
select api.people_leave_request_command(${ids},${key("join.leave.approve")},pg_temp.leave_state('approve',pg_temp.join_balance()),2);
reset role;
select is((select status from people.leave_requests where id=pg_temp.wid('join.leave')),'approved','join: leave approved by another user');
select is(pg_temp.notices('leave'),1::bigint,'join: the leave decision reached the employee once');

-- 4. Attendance a week earlier, approved by another user.
create function pg_temp.attendance(p_action text) returns jsonb language sql as $$
 select case when p_action='create' then jsonb_build_object('action','create','id',pg_temp.wid('join.attendance'),'employee_id',pg_temp.wid('employee'),
  'calendar_version_id',pg_temp.wid('calendar-version'),
  'start_local',to_char((pg_temp.wdate()-7)::timestamp+interval '9 hours','YYYY-MM-DD"T"HH24:MI:SS'),
  'end_local',to_char((pg_temp.wdate()-7)::timestamp+interval '10 hours','YYYY-MM-DD"T"HH24:MI:SS'),
  'start_offset_seconds',19800,'end_offset_seconds',19800,'breaks','[]'::jsonb,'reason','Synthetic join time')
 else jsonb_build_object('action',p_action,'id',pg_temp.wid('join.attendance'),'employee_id',pg_temp.wid('employee'),'reason','Synthetic join time') end $$;
select pg_temp.wactor('creator');set local role authenticated;
select api.people_attendance_command(${ids},${key("join.att.create")},pg_temp.attendance('create'),0);
select api.people_attendance_command(${ids},${key("join.att.submit")},pg_temp.attendance('submit'),1);
select throws_ok($q$select api.people_attendance_command(${ids},${key("join.att.self")},pg_temp.attendance('approve'),2)$q$,
 null,null,'join: attendance author cannot approve');
reset role;select pg_temp.wactor('reviewer');set local role authenticated;
select api.people_attendance_command(${ids},${key("join.att.approve")},pg_temp.attendance('approve'),2);
reset role;
select is(pg_temp.notices('attendance'),1::bigint,'join: the attendance approval reached the employee once');

-- 5. Payroll run over both sources: prepare, submit, independent approval, post once.
select pg_temp.wactor('creator');set local role authenticated;
select pg_temp.pcmd(jsonb_build_object('action','create','id',pg_temp.wid('join.run'),'name','Synthetic join payroll',
 'start_date',pg_temp.wdate()-7,'end_date_exclusive',pg_temp.wdate()+1,'posting_date',pg_temp.wdate()-1,
 'employee_ids',jsonb_build_array(pg_temp.wid('employee')),'reason','Synthetic join run'),0,'join.run.create');
select pg_temp.pcmd(jsonb_build_object('action','prepare','id',pg_temp.wid('join.run'),'reason','Synthetic prepare'),1,'join.run.prepare');
reset role;
select is((select string_agg(s->>'source_kind',',' order by s->>'source_kind') from people_payroll.employee_calculations c,
 jsonb_array_elements(c.inputs->'sources') s where c.run_id=pg_temp.wid('join.run')),'attendance,leave',
 'join: the run froze the approved attendance and the approved leave');
select pg_temp.wactor('creator');set local role authenticated;
select pg_temp.pcmd(pg_temp.run_action('submit','join.run'),2,'join.run.submit');
select throws_ok($q$select pg_temp.pcmd(pg_temp.run_action('approve','join.run'),3,'join.run.self')$q$,
 '42501','PAYROLL_INDEPENDENT_APPROVAL_REQUIRED','join: preparer cannot approve the run');
reset role;select pg_temp.wactor('reviewer');set local role authenticated;
select pg_temp.pcmd(pg_temp.run_action('approve','join.run'),3,'join.run.approve');
reset role;select pg_temp.wactor('creator');set local role authenticated;
insert into join_responses values('post',pg_temp.pcmd(pg_temp.run_action('post','join.run'),4,'join.run.post'));
select is(pg_temp.pcmd(pg_temp.run_action('post','join.run'),4,'join.run.post'),(select response from join_responses where name='post'),
 'join: a retry of the run post replays');
select throws_ok($q$select pg_temp.pcmd(pg_temp.run_action('post','join.run'),5,'join.run.post.again')$q$,
 '55000',null,'join: a new post of the posted run is refused');
reset role;
select is(pg_temp.journals('payroll'),1::bigint,'join: the run posted one journal');
select is((select count(*) from people_payroll.payslips where run_id=pg_temp.wid('join.run')),1::bigint,'join: one payslip');
select is((select count(*) from people.work_input_seals where tenant_id=pg_temp.wid('tenant')),2::bigint,'join: both sources sealed');
select is((select sum(amount) from people_payroll.obligations where run_id=pg_temp.wid('join.run')),1030::numeric,
 'join: obligations equal net, deductions and employer cost');
select is((select sum(l.base_credit) from finance.journal_lines l join finance.journal_entries j on j.id=l.journal_entry_id
 where j.source_type='payroll' and j.source_id=pg_temp.wid('join.run') and l.account_id in (pg_temp.wid('pay.net'),pg_temp.wid('pay.deduct'),pg_temp.wid('pay.employer_control'))),
 1030::numeric,'join: the payroll journal credits match the obligations');
select is(pg_temp.notices('pay'),1::bigint,'join: the payslip reached the employee once');
select pg_temp.wactor('reader');set local role authenticated;
select is(api.people_payroll_self_payslips(${ids})->'items'->0->>'net','900.000000','join: the employee reads their own payslip');
select throws_ok($q$select api.people_payroll_runs(${ids})$q$,'42501',null,'join: the employee cannot read payroll runs');
reset role;

-- 6. Branch scope: a branch manager sees neither the other branch nor an outsider anything.
select pg_temp.wactor('branch-manager');set local role authenticated;
select throws_ok($q$select api.people_payroll_runs(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch2'))$q$,
 '42501',null,'join: branch scope blocks the other branch');
select throws_ok($q$select pg_temp.pcmd(jsonb_build_object('action','create','id',pg_temp.wid('join.run.b2'),'name','Wrong branch',
 'start_date',pg_temp.wdate()-7,'end_date_exclusive',pg_temp.wdate()+1,'posting_date',pg_temp.wdate()-1,
 'employee_ids',jsonb_build_array(pg_temp.wid('employee')),'reason','Wrong branch'),0,'join.run.b2','branch2')$q$,
 '42501',null,'join: a run cannot be created outside the branch scope');
reset role;select pg_temp.wactor('outsider');set local role authenticated;
select throws_ok($q$select api.people_payroll_payslips(${ids},pg_temp.wid('employee'))$q$,'42501',null,'join: an outsider reads no payslip');
reset role;

-- 7. Bank: settlement with transfer evidence, statement import, match.
create function pg_temp.join_settle(p_amount text) returns jsonb language sql security definer as $$
 select jsonb_build_object('action','record','id',pg_temp.wid('join.settlement'),'run_id',pg_temp.wid('join.run'),
  'posting_date',pg_temp.wdate()-1,'bank_id',pg_temp.wid('pay.bank.record'),'bank_version',1,
  'evidence_reference','SYNTHETIC-JOIN-TRANSFER','reason','Synthetic bank transfer',
  'allocations',jsonb_build_array(jsonb_build_object('obligation_id',
   (select id from people_payroll.obligations where run_id=pg_temp.wid('join.run') and kind='net'),'amount',p_amount))) $$;
select pg_temp.wactor('creator');set local role authenticated;
select throws_ok($q$select pg_temp.ps(pg_temp.join_settle('900.01'),0,'join.settle.over')$q$,'55000','PAYROLL_SETTLEMENT_EXCEEDS_DUE','join: no overpayment');
insert into join_responses values('settle',pg_temp.ps(pg_temp.join_settle('900.00'),0,'join.settle'));
select is(pg_temp.ps(pg_temp.join_settle('900.00'),0,'join.settle'),(select response from join_responses where name='settle'),'join: settlement retry replays');
select throws_ok($q$select pg_temp.ps(pg_temp.join_settle('900.00'),0,'join.settle.again')$q$,null,null,'join: the settled net cannot be paid twice');
reset role;
select is((select coalesce(sum(e.amount),0) from people_payroll.obligation_effects e join people_payroll.obligations o on o.id=e.obligation_id
 where o.run_id=pg_temp.wid('join.run') and o.kind='net'),0::numeric,'join: the net obligation is settled');
create function pg_temp.join_bank_line() returns uuid language sql security definer as $$
 select l.id from finance.journal_lines l join finance.journal_entries j on j.id=l.journal_entry_id
 where j.tenant_id=pg_temp.wid('tenant') and j.source_id=pg_temp.wid('join.settlement') and l.account_id=pg_temp.wid('pay.bank') $$;
create function pg_temp.join_import(p_id text) returns jsonb language sql as $$
 select jsonb_build_object('action','import','id',pg_temp.wid(p_id),'bank_id',pg_temp.wid('pay.bank.record'),'identity','SYNTHETIC-JOIN-STATEMENT',
  'start_date',pg_temp.wdate()-7,'end_date',pg_temp.wdate()-1,'opening','0','closing','-900',
  'lines',jsonb_build_array(jsonb_build_object('date',pg_temp.wdate()-1,'reference','SYNTHETIC-JOIN-TRANSFER','description','Payroll transfer','amount','-900'))) $$;
create function pg_temp.join_match(p_id text) returns jsonb language sql security definer as $$
 select jsonb_build_object('action','match','id',pg_temp.wid(p_id),'bank_id',pg_temp.wid('pay.bank.record'),'posting_date',pg_temp.wdate()-1,
  'reason','Synthetic payroll match','statement_line_ids',(select jsonb_agg(id) from finance.bank_statement_lines where statement_id=pg_temp.wid('join.statement')),
  'journal_line_ids',jsonb_build_array(pg_temp.join_bank_line())) $$;
select pg_temp.wactor('reviewer');set local role authenticated;
insert into join_responses values('import',api.bank_reconciliation_command(${ids},${key("join.import")},pg_temp.join_import('join.statement'),0));
select is(api.bank_reconciliation_command(${ids},${key("join.import")},pg_temp.join_import('join.statement'),0),
 (select response from join_responses where name='import'),'join: statement import replays');
select throws_ok($q$select api.bank_reconciliation_command(${ids},${key("join.import.again")},pg_temp.join_import('join.statement.copy'),0)$q$,
 '23505','BANK_STATEMENT_DUPLICATE','join: the same statement cannot be imported twice');
insert into join_responses values('match',api.bank_reconciliation_command(${ids},${key("join.match")},pg_temp.join_match('join.match'),0));
select is((select response#>>'{entity,difference}' from join_responses where name='match'),'0.000000','join: the payroll transfer matches the statement exactly');
select throws_ok($q$select api.bank_reconciliation_command(${ids},${key("join.match.again")},pg_temp.join_match('join.match.again'),0)$q$,
 '40001','BANK_LINE_ALREADY_MATCHED','join: a matched line cannot be matched again');
reset role;
select is(pg_temp.journals('payroll_settlement'),1::bigint,'join: the settlement posted one journal');
select is((select count(*) from finance.journal_entries where tenant_id=pg_temp.wid('tenant') and source_type like 'bank_adjustment%'),0::bigint,
 'join: an exact match adds no adjustment journal');
select ok(not exists(select 1 from finance.journal_entries j where j.tenant_id=pg_temp.wid('tenant')
 and (select sum(base_debit-base_credit) from finance.journal_lines l where l.journal_entry_id=j.id)<>0),'join: every journal balances');
select is((select sum(base_debit-base_credit) from finance.journal_lines where tenant_id=pg_temp.wid('tenant') and account_id=pg_temp.wid('pay.net')),0::numeric,
 'join: net pay control clears after settlement');
select is((select sum(base_debit-base_credit) from finance.journal_lines where tenant_id=pg_temp.wid('tenant') and account_id=pg_temp.wid('pay.bank')),
 (select closing from finance.bank_statements where id=pg_temp.wid('join.statement')),'join: bank ledger equals the statement closing balance');
`;

// The payroll fixture's setup only: everything before its own run.
async function joinFixture() {
  const sql = (await readFile(new URL("wave4_payroll_installed_test.sql", import.meta.url), "utf8")).replaceAll("\r\n", "\n");
  const cut = sql.indexOf("-- Test fixture helpers read headers as their owner");
  assert.ok(cut > 0, "the payroll fixture still has its run marker");
  return sql.slice(0, cut) + join;
}

// Correction journals post once: one journal per correction posting and reversal source.
const correctionsOnce = `reset role;
select ok(not exists(select source_type,source_id from finance.journal_entries where tenant_id=pg_temp.wid('tenant')
 and source_type like 'payroll%' group by source_type,source_id having count(*)>1),'post once: each payroll and correction source has one journal');
select ok(not exists(select 1 from finance.journal_entries j where j.tenant_id=pg_temp.wid('tenant')
 and (select sum(base_debit-base_credit) from finance.journal_lines l where l.journal_entry_id=j.id)<>0),'post once: every payroll journal balances');
select ok((select count(*) from finance.journal_entries where tenant_id=pg_temp.wid('tenant') and source_type like 'payroll_correction%')>0,
 'post once: corrections posted journals');`;

async function openDatabase(withLk) {
  const { migrations, candidates, tracked, pending, copies } = await pendingInstall();
  // The LK pair is either pending or installed (a tracked copy); leave it out in both forms.
  const lk = name => lkStatutoryPayroll.includes(copies.get(name) ?? name);
  const trackedApplied = withLk ? tracked : tracked.filter(name => !lk(name));
  const pendingApplied = withLk ? pending : pending.filter(name => !lk(name));
  const db = await openIsolatedDatabase();
  await db.exec(`alter table auth.users add column instance_id uuid, add column aud text, add column role text, add column updated_at timestamptz;
    alter table auth.sessions add column updated_at timestamptz;`);
  await applySqlFiles(db, [...trackedApplied.map(name => [name, migrations]), ...pendingApplied.map(name => [name, candidates])]);
  await allowLegacySelfServiceFixtures(db);
  await db.exec(tapStub);
  const applied = [...trackedApplied.filter(name => copies.has(name)).map(name => copies.get(name)), ...pendingApplied];
  return { db, applied };
}

function stripFixture(sql) {
  return sql.replaceAll("\r\n", "\n").replace(/create extension if not exists pgtap[^;]*;/g, "").replace(/rollback;\s*$/, "");
}

async function runCase(db, sql, extension) {
  try {
    await db.exec(stripFixture(sql));
    if (extension) await db.exec(extension);
    return (await db.query("select ok, description, detail from public.tap_results order by n")).rows;
  } finally {
    await db.exec("rollback").catch(() => {});
    await db.exec("truncate public.tap_results");
  }
}

const cases = [
  { label: "leave to bank reconciliation", prefix: "join:", minimum: 30, sql: joinFixture },
  { label: "payroll run, settlement and reversal", prefix: null, minimum: 0,
    sql: () => readFile(new URL("wave4_payroll_installed_test.sql", import.meta.url), "utf8") },
  { label: "payroll corrections", prefix: "post once:", minimum: 3, extension: correctionsOnce,
    sql: () => readFile(new URL("wave4_payroll_corrections_installed_test.sql", import.meta.url), "utf8") },
];

for (const withLk of [false, true]) {
  const baseline = withLk ? "installed + pending, LK statutory payroll applied" : "installed + pending, without LK statutory payroll";
  test(`Phase 5 HR and Payroll join (${baseline})`, async t => {
    const summary = [];
    const { db, applied } = await openDatabase(withLk);
    try {
      for (const name of lkStatutoryPayroll) assert.equal(applied.includes(name), withLk, name + (withLk ? " is applied" : " is left out"));
      for (const item of cases) {
        await t.test(item.label, async () => {
          const results = await runCase(db, await item.sql(), item.extension);
          const failed = results.filter(row => !row.ok);
          const own = item.prefix ? results.filter(row => row.description?.startsWith(item.prefix)) : [];
          summary.push({ case: item.label, checks: results.length, own: own.length, failed: failed.length });
          assert.deepEqual(failed, [], "every check passes");
          assert.ok(own.length >= item.minimum, "own checks ran: " + own.length);
        });
      }
    } finally {
      await db.close();
    }
    console.log(JSON.stringify({ slice: "hr-payroll-join", lk: withLk, summary }));
  });
}
