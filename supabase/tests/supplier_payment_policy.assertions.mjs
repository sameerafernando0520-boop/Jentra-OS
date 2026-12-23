// Runs in the real procure-to-pay fixture, with synthetic users only. A savepoint
// lets the normal unconfigured-group regression run against the same open bill.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";

export async function exercisePaymentPolicy({
  db, value, tenant, entity, branch, ids, today, actAs, buyer, approver, system, rpc, refuses, journalCount,
}) {
  await db.exec("savepoint payment_policy");
  await system();
  const reviewer = randomUUID(), session = randomUUID(), membership = randomUUID();
  const hq = () => actAs(reviewer, session);
  await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())", [reviewer, reviewer + "@slice.invalid"]);
  await db.query("insert into auth.sessions(id,user_id) values($1,$2)", [session, reviewer]);
  await db.query("insert into core.memberships(id,tenant_id,user_id,status) values($1,$2,$3,'active')", [membership, tenant, reviewer]);
  await buyer();
  const admin = (action, payload, expected = null) => value(
    "select api.workspace_admin_command($1,$2,$3,now(),$4,$5,$6)",
    [tenant, randomUUID(), randomUUID(), action, JSON.stringify(payload), expected]);
  const role = (await admin("create_role", { code:"hq_payments",name:"Head office reviewer",
    permissions:["finance.payments.review"],requires_mfa:true })).entity.id;
  const grant = {id:membership, role_id:role,granted:true};
  const assignment = await admin("set_assignment", grant, 1);
  assert.equal(assignment.entity.id,membership);
  await system();
  assert.equal(await value("select finance.payment_reviewer_active($1,$2)",[tenant,ids.buyer]),false,
    "owner's ability to delegate does not confer decision authority");
  // A branch-limited grant cannot set company limits or review as head office.
  await db.query("insert into core.role_permissions(tenant_id,role_id,permission_code) values($1,$2,'finance.payments.limit'),($1,$2,'finance.payments.review')",
    [tenant, ids.approverRole]);
  const bill = await value("select id from finance.open_items where source_id=$1", [ids.bill]);
  await buyer();
  await rpc("post_purchase_return", { id: ids.return, source_kind: "bill", source_id: ids.bill,
    document_date: today, reason: "Damaged item", reference: "TEST-CREDIT",
    lines: [{ line_id: ids.returnLine, source_line_id: ids.plainBill, quantity: "1", serial_ids: [] }] });
  const credit = await value("select id from finance.open_items where source_id=$1", [ids.return]);
  const id = randomUUID(), document = { document_id: id }, reference = "BANK-ALREADY-SENT";
  const command = (payload, version, ...keys) => rpc("payment_policy_command", payload, version, ...keys);
  const configure = (policy_action, values, version) =>
    command({ id: entity, reason: "Synthetic policy test", policy_action, ...values }, version);
  const detail = () => value("select detail->'payment_policy' from api.payment_proposals where id=$1", [id]);
  const group = { maximum: "3", currency: "USD" };
  const preview = (version, maximum) => value(
    "select api.preview_supplier_payment_limit($1,$2,$3,'group','USD',$4,$5)",
    [tenant, entity, branch, maximum, version]);
  await buyer();
  const proposal = (applied, selected = "350") => ({
    id, supplier_id: ids.supplier, cash_bank_account_id: ids.bank, document_date: today, exchange_rate_id: null,
    lines: [{ open_item_id: bill, amount: selected }, { open_item_id: credit, amount: applied }],
  });
  const draft = await rpc("upsert_payment_proposal", proposal("50"));
  assert.equal(draft.entity.total, "300.000000");
  const submit = () => rpc("transition_payment_proposal", { ...document, action: "submit" }, draft.entity.version);

  // LKR 50 is available. Applying only 49.99 must leave 300.01 for review.
  // Use the same document throughout so stale decisions cannot follow edits.
  await db.exec("savepoint native_currency");
  await configure("group", { maximum: "300", currency: "LKR" }, 0);
  const approveLocally = async version => {
    const pending = await rpc("transition_payment_proposal", { ...document, action: "submit" }, version);
    assert.equal(pending.entity.status, "pending_approval");
    assert.equal(pending.entity.payment_policy.stage, "local");
    await approver();
    const result = await rpc("transition_payment_proposal", { ...document, decision: "approved" }, pending.entity.version);
    await buyer();
    return result.entity;
  };
  const record = version => rpc("post_supplier_payment", { ...document, reference: "NATIVE-TRANSFER" }, version);
  const recall = version => rpc("transition_payment_proposal",
    { ...document, action: "recall", reason: "Correct applied credit" }, version);
  const claims = () => value("select count(*)::int from procurement.payment_claims where proposal_id=$1 and active", [id]);
  await refuses("fully offset bills require credit allocation", "22023", () =>
    rpc("upsert_payment_proposal", proposal("50", "50"), draft.entity.version));
  const partial = await rpc("upsert_payment_proposal", proposal("49.99"), draft.entity.version);
  const over = await approveLocally(partial.entity.version);
  assert.equal(over.payment_policy.amount, "300.01");
  assert.equal(over.payment_policy.rate, "1");
  assert.equal(over.payment_policy.stage, "head_office");
  await refuses("a second proposal cannot reuse reserved items", "55000", () =>
    rpc("upsert_payment_proposal", { ...proposal("49.99"), id: randomUUID() }));
  await refuses("one cent over needs independent review", "55000", () => record(over.version));
  await hq();
  const reject = { ...document, policy_action: "reject", policy_version: 1,
    review_revision: over.payment_policy.revision, reason: "Apply the full credit" };
  await refuses("rejection needs an explanation", "22023", () => command({ ...reject, reason: "" }, over.version));
  const rejectKeys = [randomUUID(), randomUUID()];
  const rejected = await command(reject, over.version, ...rejectKeys);
  assert.deepEqual(await command(reject, over.version, ...rejectKeys), rejected);
  await buyer();
  assert.equal((await detail()).stage, "rejected");
  await refuses("rejection prevents payment", "55000", () => record(over.version));
  assert.equal(await journalCount(id), 0);
  assert.equal(await claims(), 2, "rejection alone does not release the two reservations");
  const recalled = await recall(over.version);
  assert.equal(await claims(), 0, "an explicit recall releases both reservations");
  const corrected = await rpc("upsert_payment_proposal", proposal("50"), recalled.entity.version);
  const exact = await approveLocally(corrected.entity.version);
  assert.equal(exact.payment_policy.amount, "300");
  assert.equal(exact.payment_policy.decision, null, "resubmission clears the old decision");
  assert.equal(exact.payment_policy.stage, "ready");
  assert.equal(await claims(), 2, "resubmission reserves the corrected allocations");
  await refuses("old posting version cannot record the corrected proposal", "40001", () => record(over.version));
  const paid = await record(exact.version);
  assert.equal(paid.entity.amount, "300.000000");
  assert.equal(await journalCount(id), 1);
  assert.equal(await claims(), 0);
  await db.exec("rollback to savepoint native_currency; release savepoint native_currency");

  await db.exec("savepoint before_activation");
  const existing = await submit();
  await approver();
  const existingApproved = await rpc("transition_payment_proposal", { ...document, decision: "approved" }, existing.entity.version);
  await buyer();
  const assessment = await preview(0, "3");
  assert.equal(assessment.reviewers, 1);
  assert.equal(assessment.companies[0].missing_rate, 1);
  assert.equal(assessment.companies[0].outstanding, 1);
  assert.equal(assessment.companies[0].company_id, entity);
  await configure("group", group, 0);
  await refuses("preview version changed", "40001", () => preview(0, "3"));
  await system();
  assert.equal(await value("select count(*)::int from finance.payment_limit_history where proposal_id=$1", [id]), 1);
  await buyer();
  assert.equal((await detail()).stage, "rate_required", "even legacy unposted payments are held");
  await refuses("activation holds existing unpriced payment", "55000", () =>
    rpc("post_supplier_payment", { ...document, reference }, existingApproved.entity.version));
  await configure("rate", { currency: "LKR", rate: "0.02", date: today }, 1);
  assert.equal((await detail()).stage, "head_office", "pricing an existing payment keeps its local approval");
  await db.exec("rollback to savepoint before_activation; release savepoint before_activation");

  await configure("group", group, 0);
  await refuses("stale policy", "40001", () => configure("group", group, 0));
  await refuses("company cannot exceed group", "22023", () => configure("company", { maximum: "3.01" }, 1));
  await refuses("group currency cannot be changed underneath a limit", "22023", () => configure("group", { ...group, currency: "EUR" }, 1));
  assert.equal((await detail()).stage, "rate_required");
  await refuses("no client-supplied rate fallback", "55000", submit);
  await configure("rate", { currency: "LKR", rate: "0.01", date: today }, 1);
  const submitted = await submit();
  assert.equal(submitted.entity.payment_policy.amount, "3", "net amount converted at approved rate");
  assert.equal(submitted.entity.payment_policy.required, false, "exactly the group maximum stays local");
  await configure("rate", { currency: "LKR", rate: "0.02", date: today }, 2);
  assert.equal((await detail()).rate_version, 2, "new FX rate never changes an existing submission");
  await configure("company", { maximum: "2.99" }, 3);
  assert.equal((await detail()).required, true, "outstanding locally pending payment sees a new lower limit");
  await configure("company", { maximum: "3" }, 4);
  await approver();
  await refuses("branch cannot manage company policy", "42501", () => configure("company", { maximum: "1" }, 5));
  const approved = await rpc("transition_payment_proposal", { ...document, decision: "approved" }, submitted.entity.version);
  const version = approved.entity.version;
  assert.equal(approved.entity.payment_policy.stage, "ready");
  await hq();
  assert.equal(await value("select count(*)::int from api.payment_proposals where id=$1", [id]), 0);
  await refuses("reviewer cannot configure policy", "42501", () => configure("group", group, 5));
  await buyer();
  const post = (...keys) => rpc("post_supplier_payment", { ...document, reference }, version, ...keys);
  await db.exec("savepoint at_boundary");
  await post();
  assert.equal(await journalCount(id), 1);
  await db.exec("rollback to savepoint at_boundary; release savepoint at_boundary");
  const sent = { ...document, policy_action: "sent", reference, policy_version: 5, review_revision: 1 };
  await command(sent, version);
  await configure("group", { ...group, maximum: "2.99" }, 5);
  assert.equal((await detail()).stage, "head_office");
  await refuses("pre-policy approval no longer sufficient", "55000", post);
  await refuses("sent item cannot be released", "55000", () => rpc("transition_payment_proposal", {
    ...document, action: "cancel", reason: "invalid cancellation",
  }, version));
  assert.equal(await journalCount(id), 0, "denial rolls back the entire journal");
  assert.equal(await value("select count(*)::int from procurement.payment_claims where proposal_id=$1 and active", [id]), 2);
  const decision = { ...document, policy_action: "approve", reason: "Bank reference verified", policy_version: 6, review_revision: 2 };
  await refuses("preparer cannot give group approval", "42501", () => command(decision, version));
  await approver();
  await refuses("branch reviewer cannot act for group", "42501", () => command(decision, version));
  await hq();
  assert.equal((await detail()).can_review, true);
  await refuses("reviewer cannot post", "42501", post);
  await refuses("reviewer cannot read private checks", "42501", () => db.query("select * from finance.payment_checks"));
  await refuses("stale decision", "40001", () => command({ ...decision, policy_version: 5 }, version));
  await refuses("sent item needs explanation", "22023", () => command({ ...decision, reason: "" }, version));
  const keys = [randomUUID(), randomUUID()];
  const reviewed = await command(decision, version, ...keys);
  assert.deepEqual(await command(decision, version, ...keys), reviewed);
  assert.equal(await value("select count(*)::int from api.payment_proposals where id=$1", [id]), 0);
  await buyer();
  await db.exec("savepoint removed_reviewer");
  await admin("set_assignment", {...grant, granted:false},assignment.entity.version);
  assert.equal((await detail()).stage, "head_office", "post must recheck the reviewer's authority");
  await refuses("revoked reviewer cannot release the payment", "55000",post);
  await db.exec("rollback to savepoint removed_reviewer; release savepoint removed_reviewer");
  await configure("group", { ...group, maximum: "1" }, 6);
  assert.equal((await detail()).stage, "ready", "prior head office approval is preserved");
  await refuses("must use exact bank reference", "55000", () =>
    rpc("post_supplier_payment", { ...document, reference: "OTHER" }, version));
  const postingKeys = [randomUUID(), randomUUID()];
  const posted = await post(...postingKeys);
  await configure("group", { ...group, maximum: "0" }, 7);
  assert.deepEqual(await post(...postingKeys), posted, "lost receipt still replays after another policy change");
  assert.equal((await detail()).version, 7, "posted comparison is frozen");
  assert.equal(await journalCount(id), 1);
  await db.exec("rollback to savepoint payment_policy; release savepoint payment_policy");
}
