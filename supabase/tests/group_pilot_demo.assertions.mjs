import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { seedBooks } from "./group_pilot_demo.finance.mjs";

// The caller owns a transaction on a disposable database. Native contention
// tests may perform the same limit change between independent transactions.
export async function runGroupDemo(db, { beforeLimitChange } = {}) {
  const query = (sql, args = []) => db.query(sql, args);
  const value = async (sql, args) => Object.values((await query(sql, args)).rows[0])[0];
  const api = (name, ...args) => value(`select api.${name}(${args.map((_, i) => "$" + (i + 1))})`, args);
  const accounts = ["owner", "manager", "reports", "preparer", "approver", "recorder", "reviewer", "limits", "outsider"];
  const users = {};
  const timestamp = await value("select floor(extract(epoch from now()))::int");
  for (const name of accounts) {
    const user = users[name] = { id: randomUUID(), session: randomUUID(), membership: randomUUID() };
    await query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",
      [user.id, name + "@pilot.invalid"]);
    await query("insert into auth.sessions(id,user_id) values($1,$2)", [user.session, user.id]);
  }
  const as = async (name, mfa = true) => {
    const user = users[name];
    await db.exec("reset role");
    await query("select set_config('request.jwt.claims',$1,true)", [JSON.stringify({
      sub: user.id, role: "authenticated", aal: mfa ? "aal2" : "aal1", session_id: user.session,
      amr: mfa ? [{ method: "totp", timestamp }] : [],
    })]);
    await db.exec("set local role authenticated");
  };
  let denied = 0;
  const refuse = async (work, code = "42501") => {
    await db.exec("savepoint forbidden_action");
    await assert.rejects(work, { code });
    await db.exec("rollback to savepoint forbidden_action; release savepoint forbidden_action");
    denied++;
  };

  await as("outsider");
  const other = await api("bootstrap_tenant", "Other Group", "other-group", "Other Trading", "OT", "Branch A", "OTA");
  await as("owner");
  const group = await api("bootstrap_tenant", "Demo Group", "pilot-group", "Demo Trading", "DT", "Branch A", "DTA");
  const tenant = group.tenant_id;
  const trading = { code: "DT", entity: group.legal_entity_id, a: group.branch_id, b: randomUUID(),
    currency: "LKR", amounts: [260, 100, -60], revenue: 500, net: 300 };
  const services = { code: "DS", entity: randomUUID(), a: randomUUID(), b: randomUUID(),
    currency: "USD", amounts: [18, 7, -5], revenue: 50, net: 20 };
  const companies = [trading, services];
  const actor = users.owner.id;

  await db.exec("reset role");
  const date = await value("select core.legal_entity_business_date($1,$2)::text", [tenant, trading.entity]);
  await query(`insert into core.legal_entities(id,tenant_id,name,code,currency_code,timezone,rounding_scale,created_by)
    values($1,$2,'Demo Services','DS','USD','Asia/Colombo',2,$3)`, [services.entity, tenant, actor]);
  for (const company of companies) {
    for (const branch of company === services ? ["a", "b"] : ["b"]) {
      await query(`insert into core.branches(id,tenant_id,legal_entity_id,name,code,created_by)
        values($1,$2,$3,$4,$5,$6)`, [company[branch], tenant, company.entity,
        "Branch " + branch.toUpperCase(), company.code + branch.toUpperCase(), actor]);
    }
  }
  await query("update billing.tenant_subscriptions set seats=12 where tenant_id=$1", [tenant]);
  await query(`insert into billing.plan_entitlements(plan_code,entitlement_code,enabled)
    select plan_code,'module.people',true from billing.tenant_subscriptions where tenant_id=$1
    on conflict(plan_code,entitlement_code) do update set enabled=true`, [tenant]);
  for (const name of accounts.filter(name => !["owner", "outsider"].includes(name))) {
    await query("insert into core.memberships(id,tenant_id,user_id,status) values($1,$2,$3,'active')",
      [users[name].membership, tenant, users[name].id]);
  }
  const supplier = await value(`insert into crm.parties(tenant_id,code,legal_name,display_name,kind,created_by,updated_by)
    values($1,'PILOT','Demo Supplier','Demo Supplier','supplier',$2,$2) returning id`, [tenant, actor]);

  // The owner delegates the roles through the public administration commands.
  const admin = (action, payload, version = null) => value(
    "select api.workspace_admin_command($1,$2,$3,now(),$4,$5,$6)",
    [tenant, randomUUID(), randomUUID(), action, payload, version]);
  const grant = async (name, permissions, scope = {}) => {
    const role = (await admin("create_role", { code: "demo_" + name, name: "Demo " + name,
      permissions, requires_mfa: true })).entity.id;
    const payload = { id: users[name].membership, role_id: role, granted: true, ...scope };
    const result = await admin("set_assignment", payload, 1);
    return { role, revoke: () => admin("set_assignment", { ...payload, granted: false }, result.entity.version) };
  };
  await as("owner");
  const reportAccess = await grant("reports", ["finance.view", "finance.balances.view"]);
  await grant("preparer", ["finance.payments.manage"]);
  const local = await grant("approver", ["workflow.approvals.decide", "finance.payments.manage"]);
  await grant("recorder", ["finance.payments.post"]);
  await grant("reviewer", ["finance.payments.review"]);
  await grant("limits", ["finance.payments.limit"], { legal_entity_id: services.entity });

  const assign = (scopes, current) => api("organization_save_manager_locations", tenant, users.manager.membership,
    "hr", JSON.stringify(scopes), null, current?.id ?? null, current?.version ?? null, scopes.length === 0);
  const tradingAll = { legal_entity_id: trading.entity, branch_id: null };
  const servicesA = { legal_entity_id: services.entity, branch_id: services.a };
  const queue = async (groupId = tenant) => (await api("organization_action_queue_page", groupId)).items;
  const access = company => api("workspace_access", tenant, company.entity, company.a);
  const compare = () => api("compare_company_reports", tenant, date, companies.map(c => c.entity));
  const appointment = await assign([tradingAll, servicesA]);
  assert.equal(appointment.locations.length, 2);
  const tasks = [];
  for (const company of companies) {
    for (const branch of [company.a, company.b]) {
      tasks.push(await api("organization_create_work_item", tenant, "hr", "Review roster", null,
        company.entity, branch, branch === services.b ? null : users.manager.membership, null));
    }
  }
  // Even in the same branch, a department manager cannot decide another
  // department's work. The owner sees these queues together.
  const otherTasks = {
    finance: "Reconcile bank results", inventory: "Verify stock receipt", procurement: "Check supplier bills",
    sales: "Verify customer confirmation", projects: "Review time entries", service: "Check service parts",
  };
  for (const [department, title] of Object.entries(otherTasks)) {
    tasks.push(await api("organization_create_work_item", tenant, department, title, null, trading.entity, trading.a));
  }
  const allWork = await queue();
  assert.equal(allWork.length, tasks.length);
  const departments = [...new Set(allWork.map(item => item.department))].sort();
  assert.deepEqual(departments, ["hr", ...Object.keys(otherTasks)].sort());
  await as("manager");
  assert.deepEqual((await queue()).map(x => [x.company_name, x.branch_name]).sort(), [
    ["Demo Services", "Branch A"], ["Demo Trading", "Branch A"], ["Demo Trading", "Branch B"],
  ]);
  assert.deepEqual((await api("workspace_locations", tenant, services.entity)).map(x => x.id), [services.a]);
  assert.ok((await access(services)).permissions.includes("people.leave.approve"));
  const firstRevision = (await access(trading)).revision;
  await refuse(compare);
  const decide = task => api("organization_decide_work_item", tenant, task.id, task.version, "done", null);
  await refuse(() => decide(tasks[3]));
  await refuse(() => decide(tasks[4]));
  const employee = randomUUID();
  const directory = (company, branch) => api("people_employee_directory", tenant, company.entity, branch);
  await value(`select api.people_employee_command($1,$2,$3,$4,$5,now(),$6,0)`,
    [tenant, services.entity, services.a, randomUUID(), randomUUID(), {
      action: "create", id: employee, code: "DS01", display_name: "Demo colleague", work_email: null,
      start_date: date, job_title: "Service coordinator", employment_type: "permanent",
    }]);
  assert.ok(JSON.stringify(await directory(services, services.a)).includes(employee));
  await refuse(() => directory(services, services.b));
  await as("owner");
  const narrowed = await assign([tradingAll], appointment);
  await as("manager");
  assert.notEqual((await access(trading)).revision, firstRevision);
  await refuse(() => access(services));
  await refuse(() => directory(services, services.a));
  await refuse(() => decide(tasks[2]));
  await decide(tasks[0]);
  assert.deepEqual((await queue()).map(x => x.id), [tasks[1].id]);

  await as("owner");
  await db.exec("reset role");
  for (const company of companies) {
    const seeded = await seedBooks({ query, value, tenant, actor, supplier, date, approverRole: local.role }, company);
    Object.assign(company, seeded);
  }
  const rpc = (company, name, payload, version = null, command = randomUUID(), key = randomUUID()) =>
    value(`select api.${name}($1,$2,$3,$4,$5,now(),$6,$7)`, [tenant, company.entity, company.a, command, key, payload, version]);
  const policy = (company, action, payload, version) => rpc(company, "payment_policy_command", {
    id: company.entity, policy_action: action, reason: "Demo policy", ...payload,
  }, version);

  await as("owner");
  await policy(trading, "group", { maximum: "6200", currency: "LKR" }, 0);
  await policy(trading, "rate", { currency: "USD", rate: "310", date }, 1);
  for (const company of companies) {
    await rpc(company, "generate_financial_statement", {
      id: randomUUID(), kind: "profit_loss", period_id: company.period, as_of: date,
    }, 0);
    await as("preparer");
    const draft = (await rpc(company, "upsert_payment_proposal", company.proposal)).entity;
    const submit = { document_id: company.proposal.id, action: "submit" };
    const pending = (await rpc(company, "transition_payment_proposal", submit, draft.version)).entity;
    await as("approver");
    const approved = (await rpc(company, "transition_payment_proposal", {
      document_id: company.proposal.id, decision: "approved",
    }, pending.version)).entity;
    assert.equal(approved.payment_policy.stage, "ready");
    assert.equal(approved.payment_policy.amount, company === trading ? "300" : "6200");
    company.version = approved.version;
    await as("owner");
  }

  await as("reports");
  const statementSummary = reports => reports.map(r => [
    r.name, r.currency, Number(r.statement.revenue), Number(r.statement.expenses), Number(r.statement.net_profit),
  ]);
  const balances = reports => reports.map(r => r.balances.map(b => [b.kind, b.currency_code, Number(b.amount)]));
  const original = await compare();
  assert.deepEqual(statementSummary(original), [
    ["Demo Trading", "LKR", 500, 300, 200], ["Demo Services", "USD", 50, 20, 30],
  ]);
  assert.deepEqual(balances(original), [[["AP", "LKR", 300]], [["AP", "USD", 20]]]);
  await refuse(() => policy(services, "company", { maximum: "6000" }, 2));
  assert.equal(await value("select count(*)::int from api.payment_proposals"), 0);
  await as("reviewer");
  assert.equal((await queue()).length, 0);
  await refuse(compare);
  await as("outsider");
  assert.deepEqual(await api("workspace_locations", tenant, null), []);
  assert.equal((await api("workspace_locations", other.tenant_id, null)).length, 1);
  await refuse(() => queue());
  await refuse(compare);
  await refuse(() => access(services));

  const proposalId = services.proposal.id;
  await as("limits");
  await refuse(() => policy(trading, "company", { maximum: "6000" }, 2));
  await refuse(() => policy(services, "company", { maximum: "6300" }, 2), "22023");
  const impact = await api("preview_supplier_payment_limit", tenant, services.entity, services.a,
    "company", "LKR", "6000", 2);
  assert.deepEqual(impact.companies.map(c => [c.company_id, c.outstanding, c.needs_review]), [[services.entity, 1, 1]]);
  const lowerLimit = async () => {
    await as("limits");
    return policy(services, "company", { maximum: "6000" }, 2);
  };
  await db.exec("reset role");
  const changed = await beforeLimitChange?.({
    tenant, entity: services.entity, branch: services.a, proposalId, proposalVersion: services.version,
    recorder: users.recorder.id, recorderSession: users.recorder.session, policyVersion: 2,
    limitManager: users.limits.id, limitManagerSession: users.limits.session,
  }, lowerLimit);
  if (!changed) await lowerLimit();
  const post = (company, ...keys) => rpc(company, "post_supplier_payment", {
    document_id: company.proposal.id, reference: "DEMO-" + company.code,
  }, company.version, ...keys);
  await as("recorder");
  await refuse(() => post(services), "55000");
  await post(trading);
  await as("reviewer", false);
  assert.deepEqual((await queue()).filter(item => item.source === "head_office"), []);
  await as("reviewer");
  const outstanding = await queue();
  assert.deepEqual(outstanding.map(item => [item.company_name, item.branch_name, item.source, item.source_id]),
    [["Demo Services", "Branch A", "head_office", proposalId]]);
  await refuse(() => post(services));
  const assessment = await value("select detail->'payment_policy' from api.payment_proposals where id=$1", [proposalId]);
  assert.equal(assessment.can_review, true);
  assert.equal(assessment.amount, "6200");
  assert.equal(Number(assessment.limit), 6000);
  await rpc(services, "payment_policy_command", {
    document_id: proposalId, policy_action: "approve", reason: "Reviewed applied supplier credit",
    policy_version: assessment.version, review_revision: assessment.revision,
  }, services.version);
  assert.equal((await queue()).length, 0);
  await as("recorder");
  const keys = [randomUUID(), randomUUID()];
  const receipt = await post(services, ...keys);
  assert.deepEqual(await post(services, ...keys), receipt);
  await as("reports");
  const paid = await compare();
  assert.deepEqual(statementSummary(paid), statementSummary(original));
  assert.deepEqual(balances(paid), [[["AP", "LKR", 0]], [["AP", "USD", 0]]]);

  await as("owner");
  await reportAccess.revoke();
  await assign([], narrowed);
  await as("manager");
  assert.deepEqual(await queue(), []);
  assert.deepEqual(await api("workspace_locations", tenant, null), []);
  await as("reports");
  await refuse(compare);
  await db.exec("reset role");
  const { rows: ledger } = await query(`select j.currency_code, count(distinct j.id)::int as journals,
    trim_scale(sum(l.base_debit))::text as debits, trim_scale(sum(l.base_credit))::text as credits
    from finance.journal_entries j join finance.journal_lines l on j.id=l.journal_entry_id
    where j.tenant_id=$1 and j.source_type='supplier_payment' and j.status='posted'
    group by j.currency_code order by j.currency_code`, [tenant]);
  assert.deepEqual(ledger, companies.map(c => ({
    currency_code: c.currency, journals: 1, debits: String(c.net), credits: String(c.net),
  })));
  assert.equal(await value("select count(*)::int from procurement.payment_claims where tenant_id=$1 and active", [tenant]), 0);
  // A net zero could still hide one unsettled bill and an unused credit.
  assert.equal(await value(`select count(*)::int from finance.open_items o where o.tenant_id=$1
    and o.kind='AP' and (finance.flow_residual(o.tenant_id,o.id)->>'amount')::numeric <> 0`, [tenant]), 0);
  return {
    actors: accounts.length, companies: companies.length, departments, activeTasksAtStart: tasks.length,
    deniedActions: denied, approvedByHeadOffice: outstanding.length, posted: ledger,
    supplierBalancesAfter: balances(paid), rosterAndReportRevocationChecked: true,
  };
}
