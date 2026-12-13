// Phase 5, Field Sales (docs/development/next-release-plan.md): a field
// representative's mobile order for an assigned customer, through company
// approval, the customer's email confirmation, company confirmation after a
// credit review, delivery, the customer's separate delivery acknowledgement,
// invoice and receipt. Runs on the installed state: the tracked migrations,
// which include the Field Sales candidates installed on 18 November 2026, then
// every pending candidate. The Field Sales exercises under
// supabase/candidates/tests each run right after their own candidate, so this
// suite drives the final commands instead. Every step runs through its client
// RPC as an AAL2 user (or the anonymous recipient, or the mail worker's
// service role); invoice and receipt use the same commands as
// order_to_cash_slice.test.mjs. Master data is seeded directly. Synthetic data
// only; no hosted database, credentials, mail provider or account is touched.
import assert from "node:assert/strict";
import { createHash, randomUUID } from "node:crypto";
import test from "node:test";
import { sendOne } from "../../workers/field-sales/mail_worker.mjs";
import { allowLegacySelfServiceFixtures, applySqlFiles, enableFieldSalesModule, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";

const flowLifecycle = {
  states: ["draft", "submitted", "approved", "rejected", "posted", "settled", "fulfilled", "closed", "cancelled", "reversed"],
  transitions: [["draft", "submitted"], ["submitted", "approved"], ["submitted", "rejected"], ["approved", "posted"],
    ["rejected", "draft"], ["draft", "cancelled"], ["submitted", "cancelled"]],
  posting_transitions: [["submitted", "posted"], ["submitted", "draft"], ["approved", "draft"]],
  requires_approval: false,
};
const accountTypes = {
  receivable_control: ["asset", "debit"], cash: ["asset", "debit"], revenue: ["revenue", "credit"],
  output_tax: ["liability", "credit"], rounding: ["expense", "debit"], exchange_gain: ["revenue", "credit"],
  exchange_loss: ["expense", "debit"], write_off: ["expense", "debit"], settlement_discount: ["expense", "debit"],
};
const mappedPurposes = ["receivable_control", "output_tax", "rounding", "exchange_gain", "exchange_loss", "write_off", "settlement_discount"];
const mailKey = "c".repeat(64);

test("Phase 5 Field Sales order to delivery acknowledgement, invoice and receipt", async t => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  const one = async (sql, args = []) => (await db.query(sql, args)).rows[0];
  const value = async (sql, args = []) => Object.values(await one(sql, args))[0];
  const ids = Object.fromEntries(["owner", "rep", "rep2", "ownerSession", "repSession", "rep2Session", "membership", "membership2",
    "fieldRole", "customer", "customer2", "unit", "product", "warehouse", "policy", "request", "contact", "challenge", "bank",
    "delivery", "deliveryLine", "deliveryChallenge", "invoice", "invoiceLine", "receipt"].map(k => [k, randomUUID()]));
  const sessions = { [ids.owner]: ids.ownerSession, [ids.rep]: ids.repSession, [ids.rep2]: ids.rep2Session };
  const steps = [];
  let blocked = null, tenant, entity, branch, today, input, preview, order, orderLine;
  const checks = [];
  const step = (name, work) => t.test(name, { skip: blocked ? "blocked by: " + blocked : false }, async () => {
    try { await work(); steps.push({ step: name, ok: true }); }
    catch (error) { blocked = name; steps.push({ step: name, ok: false, error: error.message }); throw error; }
  });
  const check = (name, ok) => { assert.ok(ok, name); checks.push(name); };
  const actAs = async (user, aal = "aal2") => {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claims',$1,true)",
      [JSON.stringify({ sub: user, aal, session_id: sessions[user] })]);
    await db.exec("set local role authenticated");
  };
  const recipient = async () => {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claims','{}',true)");
    await db.query("select set_config('request.method','POST',true)");
    await db.exec("set local role anon");
  };
  const system = () => db.exec("reset role");
  const refuses = async (label, code, work) => {
    await db.exec("savepoint refused");
    let error;
    try { await work(); } catch (caught) { error = caught; }
    await db.exec("rollback to savepoint refused; release savepoint refused");
    assert.ok(error, label + ": allowed");
    if (code) assert.equal(error.code, code, label + ": " + error.message);
    checks.push(label);
  };
  const rpc = (name, payload, version = null, command = randomUUID(), key = randomUUID()) =>
    value(`select api.${name}($1,$2,$3,$4,$5,now(),$6,$7)`, [tenant, entity, branch, command, key, payload, version]);
  const actionRpc = (name, action, payload, version = null, command = randomUUID(), key = randomUUID()) =>
    value(`select api.${name}($1,$2,$3,$4,$5,now(),$6,$7,$8)`, [tenant, entity, branch, command, key, action, payload, version]);
  const saveAndSubmit = async (upsert, documentType, payload) => {
    const draft = await rpc(upsert, payload);
    return rpc("transition_operational_document", { document_type: documentType, document_id: payload.id, action: "submit" },
      draft.entity.version);
  };
  const journalFor = source => db.query(`select a.code, sum(l.base_debit)::text debit, sum(l.base_credit)::text credit
    from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id=j.id
    join finance.accounts a on a.id=l.account_id where j.source_id=$1 group by a.code order by a.code`, [source])
    .then(r => Object.fromEntries(r.rows.map(x => [x.code, [Number(x.debit), Number(x.credit)]])));
  // The mail worker composes the real messages; the provider is a stub that records them.
  const sent = [];
  const worker = async () => {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claims','{}',true)");
    await db.exec("set local role service_role");
    const call = async (name, p) => name === "field_sales_mail_claim"
      ? value("select api.field_sales_mail_claim($1,$2)", [p.p_tenant_ids, p.p_lease_id])
      : value("select api.field_sales_mail_step($1,$2,$3,$4,$5,$6)",
        [p.p_tenant_id, p.p_job_id, p.p_lease_id, p.p_action, p.p_secret ?? null, p.p_provider_reference ?? null]);
    const result = await sendOne({ tenantIds: [tenant], rpc: call, providerKeys: { platform: "private-test-provider" },
      secretKeys: { v1: mailKey }, fetchImpl: async (url, init) => { sent.push(JSON.parse(init.body)); return Response.json({ id: randomUUID() }); } });
    assert.equal(result.state, "provider_accepted");
    return sent.at(-1).text;
  };

  try {
    await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
    await allowLegacySelfServiceFixtures(db);
    await enableFieldSalesModule(db);
    await db.exec("begin");

    await step("fixture: company, two representatives, assigned customers, price policy, ledger and mail policy", async () => {
      for (const user of [ids.owner, ids.rep, ids.rep2]) {
        await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())", [user, user + "@field.invalid"]);
        await db.query("insert into auth.sessions(id,user_id) values($1,$2)", [sessions[user], user]);
      }
      await actAs(ids.owner);
      // UTC keeps the order, delivery and posting dates on one clock, as the delivery exercise does.
      const scope = await value(`select api.bootstrap_tenant('Field Trading','field-trading','Field Trading Company','FTC',
        'Head Office','HQ','UTC','LKR',$1)`, [randomUUID()]);
      tenant = scope.tenant_id; entity = scope.legal_entity_id; branch = scope.branch_id;
      await system();
      today = await value("select (clock_timestamp() at time zone 'UTC')::date::text");
      const by = ids.owner;
      await db.query("insert into core.memberships(id,tenant_id,user_id,status) values($1,$2,$3,'active'),($4,$2,$5,'active')",
        [ids.membership, tenant, ids.rep, ids.membership2, ids.rep2]);
      await db.query("insert into core.roles(id,tenant_id,code,name,requires_mfa) values($1,$2,'field_rep','Field representative',false)",
        [ids.fieldRole, tenant]);
      // A broad role grant: the Field Sales principal row must still confine both representatives.
      await db.query("insert into core.role_permissions(tenant_id,role_id,permission_code) select $1,$2,code from core.permissions",
        [tenant, ids.fieldRole]);
      await db.query(`insert into core.role_permissions(tenant_id,role_id,permission_code) select $1,r.id,p.code
        from core.roles r cross join core.permissions p where r.tenant_id=$1 and r.code='tenant_owner' and p.code like 'sales.field.%'
        on conflict do nothing`, [tenant]);
      for (const membership of [ids.membership, ids.membership2]) {
        await db.query(`insert into core.role_assignments(tenant_id,membership_id,role_id,legal_entity_id,branch_id,created_by)
          values($1,$2,$3,$4,$5,$6)`, [tenant, membership, ids.fieldRole, entity, branch, by]);
      }
      for (const rep of [ids.rep, ids.rep2]) await db.query("insert into field_sales.principals values($1,$2)", [tenant, rep]);
      for (const [id, code] of [[ids.customer, "FIELD-C1"], [ids.customer2, "FIELD-C2"]]) {
        await db.query(`insert into crm.parties(id,tenant_id,code,legal_name,display_name,kind,credit_limit,credit_currency_code,
          payment_terms_days,created_by,updated_by) values($1,$2,$3,$3,$3,'customer',100000,'LKR',30,$4,$4)`, [id, tenant, code, by]);
        await db.query(`insert into sales.customer_credit_exposures(tenant_id,legal_entity_id,branch_id,customer_id,currency_code,
          as_of_at,created_by,updated_by) values($1,$2,$3,$4,'LKR',now(),$5,$5)`, [tenant, entity, branch, id, by]);
      }
      for (const [rep, customer] of [[ids.rep, ids.customer], [ids.rep2, ids.customer2]]) {
        await db.query(`insert into field_sales.assignments(id,tenant_id,legal_entity_id,branch_id,rep_id,customer_id,valid_from,
          valid_until,ship_to,payment_terms_days,delivery_terms) values($1,$2,$3,$4,$5,$6,now()-interval '1 day',now()+interval '7 days',
          '{"address":"Approved customer address"}',30,'Company delivery')`, [randomUUID(), tenant, entity, branch, rep, customer]);
      }
      const account = {};
      for (const [code, [type, balance]] of Object.entries(accountTypes)) {
        account[code] = randomUUID();
        await db.query(`insert into finance.accounts(id,tenant_id,legal_entity_id,code,name,account_type,normal_balance,
          created_by,updated_by) values($1,$2,$3,$4,$5,$6,$7,$8,$8)`,
          [account[code], tenant, entity, "FIELD-" + code.toUpperCase(), code, type, balance, by]);
      }
      for (const purpose of mappedPurposes) {
        await db.query(`insert into finance.posting_mappings(tenant_id,legal_entity_id,purpose,account_id,created_by,updated_by)
          values($1,$2,$3,$4,$5,$5)`, [tenant, entity, purpose, account[purpose], by]);
      }
      await db.query(`insert into finance.cash_bank_accounts(id,tenant_id,legal_entity_id,branch_id,code,name,account_kind,
        account_id,currency_code,created_by,updated_by) values($1,$2,$3,$4,'FIELD-BANK','Field bank','bank',$5,'LKR',$6,$6)`,
        [ids.bank, tenant, entity, branch, account.cash, by]);
      await db.query(`insert into finance.fiscal_periods(id,tenant_id,legal_entity_id,name,start_date,end_date,created_by,updated_by)
        values($1,$2,$3,'Field period',$4::date-1,$4::date+40,$5,$5)`, [randomUUID(), tenant, entity, today, by]);
      for (const type of ["sales_order", "delivery", "sales_invoice", "customer_receipt", "journal_entry"]) {
        await db.query(`insert into core.document_sequences(tenant_id,legal_entity_id,branch_id,document_type,prefix,created_by,updated_by)
          values($1,$2,$3,$4,$5,$6,$6) on conflict do nothing`, [tenant, entity, branch, type, "FIELD-" + type + "-", by]);
      }
      for (const type of ["delivery", "sales_invoice", "customer_receipt"]) {
        await db.query(`insert into workflow.workflow_definitions(id,tenant_id,legal_entity_id,document_type,name,status,lifecycle,
          created_by,updated_by) select $1,$2,$3,$4,$5,'active',$6,$7,$7 where not exists(select 1 from workflow.workflow_definitions
          where tenant_id=$2 and document_type=$4 and status='active')`, [randomUUID(), tenant, entity, type, "Field " + type, flowLifecycle, by]);
      }
      await db.query(`insert into inventory.units(id,tenant_id,code,name,symbol,category,precision,created_by,updated_by)
        values($1,$2,'FIELD-EA','Each','ea','quantity',3,$3,$3)`, [ids.unit, tenant, by]);
      await db.query(`insert into inventory.products(id,tenant_id,legal_entity_id,sku,name,kind,base_unit_id,revenue_account_id,
        created_by,updated_by) values($1,$2,$3,'FIELD-SERVICE-KIT','Field service kit','non_stocked',$4,$5,$6,$6)`,
        [ids.product, tenant, entity, ids.unit, account.revenue, by]);
      await db.query(`insert into core.warehouses(id,tenant_id,legal_entity_id,branch_id,code,name,created_by)
        values($1,$2,$3,$4,'FIELD-WH','Field warehouse',$5)`, [ids.warehouse, tenant, entity, branch, by]);
      await db.query(`insert into field_sales.price_policies(id,tenant_id,legal_entity_id,branch_id,customer_id,product_id,unit_id,
        currency_code,unit_price,max_discount_percent,valid_from,valid_until) values($1,$2,$3,$4,$5,$6,$7,'LKR',100,10,
        current_date-1,current_date+7)`, [ids.policy, tenant, entity, branch, ids.customer, ids.product, ids.unit]);
      const fingerprint = createHash("sha256").update(Buffer.from(mailKey, "hex")).digest("hex");
      await db.query(`insert into field_sales.mail_policies(tenant_id,enabled,provider,credential_alias,key_version,secret_key_sha256,
        sender_email,confirmation_origin,domain_evidence_sha256,reviewed_by) values($1,true,'resend','platform','v1',$2,
        'sales@example.invalid','https://jentra-os-sales.web.app',$3,$4)`, [tenant, fingerprint, "d".repeat(64), by]);
      // Mail is ready only when both the transport switch and the reviewed sender policy are on.
      await db.query("insert into field_sales.confirmation_transport(tenant_id,enabled) values($1,true)", [tenant]);
    });

    await step("order: the representative orders for an assigned customer at the governed price", async () => {
      await actAs(ids.rep);
      const portfolio = await value("select api.field_sales_customers($1,$2,$3)", [tenant, entity, branch]);
      check("the representative sees the assigned customer and not another representative's",
        portfolio.items.some(x => x.id === ids.customer) && !portfolio.items.some(x => x.id === ids.customer2));
      input = { customer_id: ids.customer, warehouse_id: ids.warehouse, requested_date: today, discount_percent: "5",
        discount_reason: "Volume order", reference: "FIELD-SLICE", notes: "",
        lines: [{ policy_id: ids.policy, policy_version: "1", quantity: "4" }] };
      const previewOf = payload => value("select api.field_sales_preview($1,$2,$3,$4)", [tenant, entity, branch, payload]);
      await refuses("an arbitrary unit price is refused", "22023",
        () => previewOf({ ...input, lines: [{ ...input.lines[0], unit_price: "1" }] }));
      await refuses("a discount above the policy ceiling is refused", "22023", () => previewOf({ ...input, discount_percent: "11" }));
      await refuses("an unassigned customer cannot be ordered for", "42501", () => previewOf({ ...input, customer_id: ids.customer2 }));
      preview = await previewOf(input);
      check("the preview prices the order exactly and leaves discount and credit to the company",
        preview.pricing.subtotal === "400.000000" && preview.pricing.grand_total === "380.000000"
        && preview.discount_state === "requested" && preview.credit_state === "company_review_required");
      const command = randomUUID(), key = randomUUID();
      const submit = () => value("select api.field_sales_command($1,$2,$3,$4,$5,now(),$6,null)",
        [tenant, entity, branch, command, key, { id: ids.request, input, source_digest: preview.source_digest }]);
      const receipt = await submit();
      check("the submission is a request, not an order or a customer acceptance", receipt.entity.company_state === "submitted"
        && receipt.entity.customer_state === "email_link_pending" && receipt.entity.canonical_order_id === null);
      assert.deepEqual(await submit(), receipt); checks.push("an exact retry returns the original submission");
      await refuses("the representative cannot approve their own discount", "42501",
        () => rpc("field_sales_company_decide", { id: ids.request, decision: "approve", reason: "self", source_digest: preview.source_digest }, 1));
      await actAs(ids.rep2);
      check("another representative does not see the request",
        (await value("select api.field_sales_subject_page($1,$2,$3)", [tenant, entity, branch])).items.length === 0);
    });

    await step("approval: the company approves independently and gets a draft canonical order", async () => {
      await actAs(ids.owner, "aal1");
      const decide = () => rpc("field_sales_company_decide",
        { id: ids.request, decision: "approve", reason: "Company discount review", source_digest: preview.source_digest }, 1);
      await refuses("the company decision needs current MFA", "42501", decide);
      await actAs(ids.owner);
      const approved = await decide();
      check("approval creates a draft canonical order only", approved.entity.company_state === "approved"
        && approved.entity.canonical_state === "draft" && approved.entity.customer_state === "email_link_pending");
      await system();
      order = await one("select * from sales.sales_orders where id=$1", [approved.entity.canonical_order_id]);
      orderLine = await value("select id from sales.sales_order_lines where sales_order_id=$1", [order.id]);
      check("the order keeps the exact total, the representative and draft status",
        order.grand_total === "380.000000" && order.salesperson_id === ids.rep && order.status === "draft");
    });

    await step("customer confirmation: an emailed link and a separate code record the customer's acceptance", async () => {
      await actAs(ids.owner);
      const contact = await actionRpc("field_sales_confirmation_company_command", "authorize_contact", { id: ids.contact,
        customer_id: ids.customer, name: "Authorized buyer", email: "buyer@example.invalid",
        authority_note: "Company reviewed commercial contact", valid_until: new Date(Date.now() + 3 * 86400000).toISOString() });
      check("the company authorizes the customer's contact", contact.entity.version === "1");
      await system();
      const request = await one("select version::text, source_digest from field_sales.order_requests where id=$1", [ids.request]);
      await actAs(ids.owner);
      const issued = await actionRpc("field_sales_confirmation_company_command", "issue_order", { id: ids.challenge,
        request_id: ids.request, request_version: request.version, source_digest: request.source_digest,
        contact_id: ids.contact, contact_version: "1" });
      check("issuing queues a message and accepts nothing", issued.entity.state === "queued_link");
      const token = (await worker()).match(/#confirm=([0-9a-f]{64})/)[1];
      await recipient();
      check("the link alone does not open the order", (await value("select api.field_sales_confirmation_request_code($1)", [token])).state === "check_email");
      const code = (await worker()).match(/code: (\d{6})/)[1];
      await recipient();
      const review = await value("select api.field_sales_confirmation_verify($1,$2)", [token, code]);
      check("the code opens the exact order for review", review.state === "review");
      const response = await value("select api.field_sales_confirmation_respond($1,$2,$3,$4,true)", [token, review.proof, "accept", "Reviewed"]);
      check("the customer's acceptance is recorded", response.state === "recorded");
      await system();
      check("customer acceptance leaves the order in draft with no delivery, invoice or receipt",
        await value("select status from sales.sales_orders where id=$1", [order.id]) === "draft"
        && await value("select count(*)=0 from sales.deliveries where tenant_id=$1", [tenant])
        && await value("select count(*)=0 from sales.sales_invoices where tenant_id=$1", [tenant]));
    });

    await step("company confirmation: confirmed only after an explicit credit review", async () => {
      await system();
      await db.query("insert into core.document_sequences(tenant_id,legal_entity_id,branch_id,document_type,prefix,created_by,updated_by) values($1,$2,$3,'sales_order','FIELD-SO-',$4,$4) on conflict do nothing",
        [tenant, entity, branch, ids.owner]);
      const payload = { document_type: "sales_order", document_id: order.id, action: "confirm" };
      const command = randomUUID(), key = randomUUID();
      const confirm = () => rpc("transition_operational_document", payload, order.version, command, key);
      await actAs(ids.rep);
      await refuses("the representative cannot confirm their own order", "42501", confirm);
      await actAs(ids.owner);
      await refuses("a field order cannot be confirmed without the reviewed credit digest", "40001", confirm);
      const credit = await value("select api.get_sales_order_credit_preview($1,$2,$3,$4)", [tenant, entity, branch, order.id]);
      check("the credit review binds the accepted customer response", credit.field_sales_request_id === ids.request
        && credit.field_customer_state === "accepted" && /^[0-9a-f]{64}$/.test(credit.field_credit_review));
      payload.source_context = { field_credit_review: credit.field_credit_review };
      await system(); await db.exec("savepoint changed_credit");
      await db.query("update sales.customer_credit_exposures set due_exposure=due_exposure+1 where customer_id=$1", [ids.customer]);
      await actAs(ids.owner);
      await refuses("a changed credit exposure needs a fresh review", "40001", confirm);
      await system(); await db.exec("rollback to savepoint changed_credit; release savepoint changed_credit");
      await actAs(ids.owner);
      const confirmed = await confirm();
      check("the company confirms the order through the canonical command", confirmed.entity.status === "confirmed");
      assert.deepEqual(await confirm(), confirmed); checks.push("a confirmation retry returns the original receipt");
      await system();
      check("the confirmation recorded a credit decision",
        await value("select exists(select 1 from sales.credit_decisions where sales_order_id=$1)", [order.id]));
      order = await one("select * from sales.sales_orders where id=$1", [order.id]);
    });

    await step("delivery: the confirmed order is delivered in full and posts once", async () => {
      await actAs(ids.owner);
      const submitted = await saveAndSubmit("upsert_delivery", "delivery", { id: ids.delivery, customer_id: ids.customer,
        document_date: today, due_date: today, currency_code: "LKR", sales_order_id: order.id, warehouse_id: ids.warehouse,
        lines: [{ line_id: ids.deliveryLine, sales_order_line_id: orderLine, base_quantity: "4" }] });
      const command = randomUUID(), key = randomUUID();
      const posted = await rpc("post_delivery", { document_id: ids.delivery }, submitted.entity.version, command, key);
      check("the delivery posts", posted.entity.status === "posted");
      assert.deepEqual(await rpc("post_delivery", { document_id: ids.delivery }, submitted.entity.version, command, key), posted);
      checks.push("a delivery retry returns the original receipt");
      await refuses("a new post command for the posted delivery is refused", null,
        () => rpc("post_delivery", { document_id: ids.delivery }, posted.entity.version));
      await system();
      check("the order line is fully delivered", await value("select delivered_quantity::text from sales.sales_order_lines where id=$1", [orderLine]) === "4.000000");
    });

    await step("delivery acknowledgement: the customer acknowledges receipt separately from the order acceptance", async () => {
      await actAs(ids.owner);
      const subject = (await value("select api.field_sales_delivery_subjects($1,$2,$3)", [tenant, entity, branch])).items.find(x => x.id === ids.delivery);
      check("the delivery subject binds the posted quantity", subject.offer.lines[0].posted_base_quantity === "4.000000"
        && subject.delivery_state === "not_requested");
      const issued = await actionRpc("field_sales_delivery_command", "issue_delivery", { id: ids.deliveryChallenge,
        delivery_id: ids.delivery, delivery_version: subject.delivery_version, delivery_digest: subject.delivery_digest,
        contact_id: ids.contact, contact_version: "1" });
      check("the delivery request is its own challenge", issued.entity.state === "queued_link" && issued.entity.delivery_id === ids.delivery);
      const token = (await worker()).match(/#delivery=([0-9a-f]{64})/)[1];
      await recipient();
      check("a delivery link cannot open the order response",
        (await value("select api.field_sales_confirmation_request_code($1)", [token])).state === "unavailable");
      check("the delivery link needs its own code", (await value("select api.field_sales_delivery_request_code($1)", [token])).state === "check_email");
      const code = (await worker()).match(/code: (\d{6})/)[1];
      await recipient();
      const review = await value("select api.field_sales_delivery_verify($1,$2)", [token, code]);
      check("the review shows posted quantities without prices", review.state === "review" && !JSON.stringify(review.offer).includes("unit_price"));
      const quantities = [{ id: ids.deliveryLine, received: "4.000000", refused: "0.000000", short: "0.000000" }];
      const acknowledged = await value("select api.field_sales_delivery_respond($1,$2,$3,$4,true)", [token, review.proof, quantities, ""]);
      check("the customer's receipt of the goods is recorded", acknowledged.state === "recorded" && acknowledged.delivery_id === ids.delivery);
      await system();
      check("the acknowledgement creates no invoice or receipt", await value("select count(*)=0 from sales.sales_invoices where tenant_id=$1", [tenant])
        && await value("select count(*)=0 from sales.customer_receipts where tenant_id=$1", [tenant]));
      await actAs(ids.owner);
      const states = (await value("select api.field_sales_confirmation_subjects($1,$2,$3)", [tenant, entity, branch])).items[0];
      check("customer acceptance, company approval and delivery acknowledgement stay separate",
        states.customer_state === "accepted" && states.company_state === "approved" && states.delivery_state !== "not_requested");
      steps.push({ step: "delivery state after acknowledgement", value: states.delivery_state });
    });

    let invoiceItem;
    await step("invoice: posted from the delivered line through the order-to-cash command, once", async () => {
      await actAs(ids.rep);
      await refuses("the field representative cannot invoice", "42501", () => rpc("upsert_sales_invoice", { id: randomUUID(),
        customer_id: ids.customer, document_date: today, due_date: today, currency_code: "LKR",
        lines: [{ line_id: randomUUID(), delivery_line_id: ids.deliveryLine, base_quantity: "4" }] }));
      await actAs(ids.owner);
      const dueDate = await value("select ($1::date+30)::text", [today]);
      const submitted = await saveAndSubmit("upsert_sales_invoice", "sales_invoice", { id: ids.invoice, customer_id: ids.customer,
        document_date: today, due_date: dueDate, currency_code: "LKR",
        lines: [{ line_id: ids.invoiceLine, delivery_line_id: ids.deliveryLine, base_quantity: "4" }] });
      const command = randomUUID(), key = randomUUID();
      const posted = await rpc("post_sales_invoice", { document_id: ids.invoice }, submitted.entity.version, command, key);
      check("the invoice posts", posted.entity.status === "posted");
      assert.deepEqual(await rpc("post_sales_invoice", { document_id: ids.invoice }, submitted.entity.version, command, key), posted);
      checks.push("an invoice retry returns the original receipt");
      await refuses("a new post command for the posted invoice is refused", null,
        () => rpc("post_sales_invoice", { document_id: ids.invoice }, posted.entity.version));
      await system();
      check("one journal for the invoice", await value("select count(*)::int from finance.journal_entries where source_id=$1", [ids.invoice]) === 1);
      invoiceItem = await one("select id, original_amount::text amount from finance.open_items where source_id=$1", [ids.invoice]);
      check("the receivable is the approved discounted total", invoiceItem.amount === "380.000000");
      assert.deepEqual(await journalFor(ids.invoice), { "FIELD-RECEIVABLE_CONTROL": [380, 0], "FIELD-REVENUE": [0, 380] });
      checks.push("the invoice journal debits receivables and credits revenue");
      check("nothing on the order is left to invoice", Number(await value("select sales.flow_order_uninvoiced($1,$2)", [tenant, order.id])) === 0);
    });

    await step("receipt: posted to the bank and allocated, the invoice is settled", async () => {
      await actAs(ids.owner);
      const submitted = await saveAndSubmit("upsert_customer_receipt", "customer_receipt", { id: ids.receipt,
        customer_id: ids.customer, document_date: today, due_date: today, currency_code: "LKR", cash_bank_account_id: ids.bank,
        amount: "380", external_reference: "FIELD-RECEIPT-1" });
      const command = randomUUID(), key = randomUUID();
      const posted = await rpc("post_customer_receipt", { document_id: ids.receipt }, submitted.entity.version, command, key);
      check("the receipt posts", posted.entity.status === "posted");
      assert.deepEqual(await rpc("post_customer_receipt", { document_id: ids.receipt }, submitted.entity.version, command, key), posted);
      checks.push("a receipt retry returns the original receipt");
      await system();
      const receiptItem = await value("select id from finance.open_items where source_id=$1", [ids.receipt]);
      await actAs(ids.owner);
      await rpc("allocate_customer_receipt", { source_open_item_id: receiptItem, posting_date: today,
        allocations: [{ target_open_item_id: invoiceItem.id, source_amount: "380", transaction_amount: "380" }] });
      await system();
      check("the invoice is settled", Number((await value("select finance.flow_residual($1,$2)", [tenant, invoiceItem.id])).amount) === 0);
      check("the receipt is fully allocated", Number((await value("select finance.flow_residual($1,$2)", [tenant, receiptItem])).amount) === 0);
      assert.deepEqual(await journalFor(ids.receipt), { "FIELD-CASH": [380, 0], "FIELD-RECEIVABLE_CONTROL": [0, 380] });
      checks.push("the receipt journal debits the bank and credits receivables");
      check("the customer's due exposure is cleared", await value(`select due_exposure::text from sales.customer_credit_exposures
        where tenant_id=$1 and customer_id=$2`, [tenant, ids.customer]) === "0.000000");
    });

    await step("ledger: each source posts once and every journal balances", async () => {
      await system();
      check("no source has more than one journal", await value(`select count(*)=0 from (select source_id from finance.journal_entries
        where tenant_id=$1 group by source_type, source_id having count(*)>1) d`, [tenant]));
      const totals = await one(`select sum(l.base_debit)::text debit, sum(l.base_credit)::text credit from finance.journal_entries j
        join finance.journal_lines l on l.journal_entry_id=j.id where j.tenant_id=$1`, [tenant]);
      check("debits equal credits across the slice", totals.debit === totals.credit);
      check("every journal balances on its own", await value(`select count(*)=0 from (select j.id from finance.journal_entries j
        join finance.journal_lines l on l.journal_entry_id=j.id where j.tenant_id=$1 group by j.id
        having sum(l.base_debit)<>sum(l.base_credit)) d`, [tenant]));
      check("no progression permits remain", await value("select count(*)=0 from field_sales.progression_permits"));
    });
  } finally {
    console.log(JSON.stringify({ slice: "field-sales-order-to-receipt", installedState: true, pendingCandidates: pending.length,
      checks: checks.length, steps }));
    await db.exec("rollback").catch(() => {});
    await db.close();
  }
});
