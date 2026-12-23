// Phase 5 first slice (docs/development/next-release-plan.md): quotation →
// order → stock reservation → delivery → invoice → receipt on the installed
// state. Applies the tracked migrations, which include the candidates installed
// on 18 November 2026, then every pending candidate, as the next hosted install
// would. Each step runs through its client RPC as an AAL2 user; a step that
// fails marks the later steps as blocked. Master data (accounts, period,
// sequences, workflows, opening stock) is seeded directly, as the wave 3
// receivables suite does. Synthetic data only; no hosted database, credentials
// or account is touched.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";

const flowLifecycle = {
  states: ["draft", "submitted", "approved", "rejected", "posted", "settled", "fulfilled", "closed", "cancelled", "reversed"],
  transitions: [["draft", "submitted"], ["submitted", "approved"], ["submitted", "rejected"], ["approved", "posted"],
    ["rejected", "draft"], ["draft", "cancelled"], ["submitted", "cancelled"]],
  posting_transitions: [["submitted", "posted"], ["submitted", "draft"], ["approved", "draft"]],
  requires_approval: false,
};
const quotationLifecycle = {
  states: ["draft", "submitted", "approved", "rejected", "posted", "settled", "fulfilled", "closed", "cancelled", "reversed"],
  transitions: [["draft", "submitted"], ["draft", "cancelled"], ["submitted", "approved"], ["submitted", "rejected"],
    ["submitted", "cancelled"], ["rejected", "draft"], ["rejected", "cancelled"], ["approved", "posted"],
    ["approved", "cancelled"], ["posted", "closed"], ["posted", "reversed"]],
  quotation_transitions: [["submitted", "draft"], ["approved", "draft"], ["approved", "accepted"], ["submitted", "accepted"],
    ["submitted", "expired"], ["approved", "expired"], ["expired", "draft"], ["expired", "cancelled"], ["accepted", "cancelled"]],
};
const accountTypes = {
  receivable_control: ["asset", "debit"], inventory: ["asset", "debit"], cash: ["asset", "debit"],
  revenue: ["revenue", "credit"], cogs: ["expense", "debit"], output_tax: ["liability", "credit"],
  rounding: ["expense", "debit"], exchange_gain: ["revenue", "credit"], exchange_loss: ["expense", "debit"],
  write_off: ["expense", "debit"], settlement_discount: ["expense", "debit"],
};
const mappedPurposes = ["receivable_control", "output_tax", "rounding", "exchange_gain", "exchange_loss", "write_off", "settlement_discount"];

test("Phase 5 order-to-cash slice on the installed state", async t => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  const one = async (sql, args = []) => (await db.query(sql, args)).rows[0];
  const value = async (sql, args = []) => Object.values(await one(sql, args))[0];
  const ids = Object.fromEntries(["seller", "approver", "sellerSession", "approverSession", "approverMembership", "approverRole",
    "customer", "unit", "product", "warehouse", "balance", "bank", "quotation", "delivery", "deliveryLine", "invoice",
    "invoiceLine", "receipt"].map(key => [key, randomUUID()]));
  const steps = [];
  let blocked = null;
  const step = (name, work) => t.test(name, { skip: blocked ? "blocked by: " + blocked : false }, async () => {
    try { await work(); steps.push({ step: name, result: "passed" }); }
    catch (error) { blocked = name; steps.push({ step: name, result: "failed", error: error.message }); throw error; }
  });
  const actAs = async (user, session) => {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claims',$1,true)",
      [JSON.stringify({ sub: user, role: "authenticated", aal: "aal2", session_id: session })]);
    await db.exec("set local role authenticated");
  };
  // An expected refusal runs inside a savepoint so the slice's transaction survives it.
  const refuses = async (label, code, work) => {
    await db.exec("savepoint slice_refusal");
    let error;
    try { await work(); } catch (caught) { error = caught; }
    await db.exec("rollback to savepoint slice_refusal; release savepoint slice_refusal");
    assert.ok(error, label + ": allowed");
    if (code) assert.equal(error.code, code, label + ": " + error.message);
    return error;
  };
  const seller = () => actAs(ids.seller, ids.sellerSession);
  const system = () => db.exec("reset role");
  let scope, tenant, entity, branch, today, quotationVersion, order, orderLine;
  const rpc = (name, payload, version = null, command = randomUUID(), key = randomUUID()) =>
    value(`select api.${name}($1,$2,$3,$4,$5,now(),$6,$7)`, [tenant, entity, branch, command, key, payload, version]);
  const saveAndSubmit = async (upsert, documentType, payload) => {
    const draft = await rpc(upsert, payload);
    return rpc("transition_operational_document", { document_type: documentType, document_id: payload.id, action: "submit" },
      draft.entity.version);
  };
  const journalFor = source => db.query(`select a.code, sum(l.base_debit)::text debit, sum(l.base_credit)::text credit
    from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id = j.id
    join finance.accounts a on a.id = l.account_id where j.source_id = $1 group by a.code order by a.code`, [source])
    .then(result => Object.fromEntries(result.rows.map(row => [row.code, [Number(row.debit), Number(row.credit)]])));

  try {
    await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
    await allowLegacySelfServiceFixtures(db);
    await db.exec("begin");

    await step("fixture: tenant, approver, customer, ledger, period, sequences, workflows, opening stock", async () => {
      for (const [user, session] of [[ids.seller, ids.sellerSession], [ids.approver, ids.approverSession]]) {
        await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())", [user, user + "@slice.invalid"]);
        await db.query("insert into auth.sessions(id,user_id) values($1,$2)", [session, user]);
      }
      await seller();
      scope = await value(`select api.bootstrap_tenant('Slice Trading','slice-trading','Slice Trading Company','STC',
        'Head Office','HQ','Asia/Colombo','LKR',$1)`, [randomUUID()]);
      ({ tenant_id: tenant, legal_entity_id: entity, branch_id: branch } = scope);
      await system();
      today = await value("select core.legal_entity_business_date($1,$2)::text", [tenant, entity]);
      // Fixed instants keep the month boundary covered in daytime CI runs.
      for (const [instant, expected] of [
        ['2026-08-31 18:29:59+00', '2026-08-31'],
        ['2026-08-31 18:30:00+00', '2026-09-01'],
      ]) {
        assert.equal(await value("select core.legal_entity_business_date($1,$2,$3)::text",
          [tenant, entity, instant]), expected);
      }
      const by = ids.seller;
      await db.query("insert into core.memberships(id,tenant_id,user_id,status) values($1,$2,$3,'active')",
        [ids.approverMembership, tenant, ids.approver]);
      await db.query("insert into core.roles(id,tenant_id,code,name,requires_mfa) values($1,$2,'slice_approver','Slice approver',true)",
        [ids.approverRole, tenant]);
      const approverCodes = ["workflow.approvals.decide", "sales.quotations.view"];
      const granted = await db.query(`insert into core.role_permissions(tenant_id,role_id,permission_code)
        select $1,$2,code from core.permissions where code = any($3) returning permission_code`, [tenant, ids.approverRole, approverCodes]);
      assert.equal(granted.rows.length, approverCodes.length, "every approver permission code exists");
      await db.query(`insert into core.role_assignments(tenant_id,membership_id,role_id,legal_entity_id,branch_id,created_by)
        values($1,$2,$3,$4,$5,$6)`, [tenant, ids.approverMembership, ids.approverRole, entity, branch, by]);
      await db.query(`insert into crm.parties(id,tenant_id,code,legal_name,display_name,kind,credit_limit,credit_currency_code,
        payment_terms_days,created_by,updated_by) values($1,$2,'SLICE-CUSTOMER','Slice Customer (Pvt) Ltd','Slice Customer',
        'customer',1000000,'LKR',30,$3,$3)`, [ids.customer, tenant, by]);
      const account = {};
      for (const [code, [type, balance]] of Object.entries(accountTypes)) {
        account[code] = randomUUID();
        await db.query(`insert into finance.accounts(id,tenant_id,legal_entity_id,code,name,account_type,normal_balance,
          created_by,updated_by) values($1,$2,$3,$4,$5,$6,$7,$8,$8)`,
          [account[code], tenant, entity, "SLICE-" + code.toUpperCase(), code, type, balance, by]);
      }
      for (const purpose of mappedPurposes) {
        await db.query(`insert into finance.posting_mappings(tenant_id,legal_entity_id,purpose,account_id,created_by,updated_by)
          values($1,$2,$3,$4,$5,$5)`, [tenant, entity, purpose, account[purpose], by]);
      }
      await db.query(`insert into finance.cash_bank_accounts(id,tenant_id,legal_entity_id,branch_id,code,name,account_kind,
        account_id,currency_code,created_by,updated_by) values($1,$2,$3,$4,'SLICE-BANK','Slice bank','bank',$5,'LKR',$6,$6)`,
        [ids.bank, tenant, entity, branch, account.cash, by]);
      await db.query(`insert into finance.fiscal_periods(id,tenant_id,legal_entity_id,name,start_date,end_date,created_by,updated_by)
        select $1,$2,$3,'Slice period',$4::date-1,$4::date+40,$5,$5 where not exists(select 1 from finance.fiscal_periods
        where tenant_id=$2 and legal_entity_id=$3 and $4::date between start_date and end_date)`, [randomUUID(), tenant, entity, today, by]);
      for (const type of ["sales_quotation", "sales_order", "delivery", "sales_invoice", "customer_receipt", "journal_entry"]) {
        await db.query(`insert into core.document_sequences(tenant_id,legal_entity_id,branch_id,document_type,prefix,created_by,updated_by)
          values($1,$2,$3,$4,$5,$6,$6) on conflict do nothing`, [tenant, entity, branch, type, "SLICE-" + type + "-", by]);
      }
      for (const [type, lifecycle] of [["sales_quotation", quotationLifecycle], ["delivery", flowLifecycle],
        ["sales_invoice", flowLifecycle], ["customer_receipt", flowLifecycle]]) {
        await db.query(`insert into workflow.workflow_definitions(id,tenant_id,legal_entity_id,document_type,name,status,lifecycle,
          created_by,updated_by) select $1,$2,$3,$4,$5,'active',$6,$7,$7 where not exists(select 1 from workflow.workflow_definitions
          where tenant_id=$2 and document_type=$4 and status='active')`, [randomUUID(), tenant, entity, type, "Slice " + type, lifecycle, by]);
      }
      await db.query(`insert into workflow.approval_matrix_steps(id,tenant_id,workflow_definition_id,role_id,step_order,
        minimum_amount,maximum_amount,currency_code,created_by,updated_by) select $1,$2,id,$3,1,0,1000000,'LKR',$4,$4
        from workflow.workflow_definitions where tenant_id=$2 and document_type='sales_quotation' and status='active'`,
        [randomUUID(), tenant, ids.approverRole, by]);
      await db.query(`insert into inventory.units(id,tenant_id,code,name,symbol,category,precision,created_by,updated_by)
        values($1,$2,'SLICE-EA','Each','ea','quantity',3,$3,$3)`, [ids.unit, tenant, by]);
      await db.query(`insert into inventory.products(id,tenant_id,legal_entity_id,sku,name,kind,base_unit_id,tracking_mode,
        revenue_account_id,inventory_account_id,cogs_account_id,created_by,updated_by)
        values($1,$2,$3,'SLICE-PUMP','Slice pump','stocked',$4,'none',$5,$6,$7,$8,$8)`,
        [ids.product, tenant, entity, ids.unit, account.revenue, account.inventory, account.cogs, by]);
      await db.query(`insert into core.warehouses(id,tenant_id,legal_entity_id,branch_id,code,name,created_by)
        values($1,$2,$3,$4,'SLICE-WH','Slice warehouse',$5)`, [ids.warehouse, tenant, entity, branch, by]);
      await db.query(`insert into inventory.stock_balances(id,tenant_id,legal_entity_id,branch_id,warehouse_id,product_id,
        on_hand_quantity,created_by,updated_by) values($1,$2,$3,$4,$5,$6,10,$7,$7)`, [ids.balance, tenant, entity, branch, ids.warehouse, ids.product, by]);
      await db.query(`insert into inventory.stock_valuations(tenant_id,legal_entity_id,branch_id,stock_balance_id,carrying_value,
        created_by,updated_by) values($1,$2,$3,$4,600,$5,$5)`, [tenant, entity, branch, ids.balance, by]);
    });

    await step("quotation: submitted, approved by another user, accepted", async () => {
      await seller();
      const validUntil = await value("select ($1::date+30)::text", [today]);
      const draft = await rpc("upsert_sales_quotation", {
        id: ids.quotation, customer_id: ids.customer, salesperson_id: ids.seller, quotation_date: today, valid_until: validUntil,
        rate_date: today, currency_code: "LKR", exchange_rate: "1", payment_terms_days: 30, delivery_terms: "Ex warehouse",
        header_discount_amount: "0", notes: "Phase 5 slice", lines: [{ product_id: ids.product, unit_id: ids.unit,
          description: "Slice pump", quantity: "4", base_quantity: "4", conversion_numerator: "1", conversion_denominator: "1",
          unit_price: "150" }] });
      const submitted = await rpc("transition_operational_document",
        { document_type: "sales_quotation", document_id: ids.quotation, action: "submit" }, draft.entity.version);
      assert.equal(submitted.entity.status, "pending_approval");
      await refuses("the seller cannot approve their own quotation", "42501", () => rpc("decide_operational_approval",
        { document_type: "sales_quotation", document_id: ids.quotation, decision: "approved", note: "Self approval" },
        submitted.entity.version));
      await actAs(ids.approver, ids.approverSession);
      const approved = await rpc("decide_operational_approval", { document_type: "sales_quotation", document_id: ids.quotation,
        decision: "approved", note: "Terms approved" }, submitted.entity.version);
      assert.equal(approved.entity.status, "approved");
      await seller();
      const accepted = await rpc("transition_operational_document", { document_type: "sales_quotation",
        document_id: ids.quotation, action: "accept", reason: "Customer accepted by email" }, approved.entity.version);
      assert.equal(accepted.entity.status, "accepted");
      assert.equal(accepted.entity.grand_total, "600.000000");
      quotationVersion = accepted.entity.version;
    });

    await step("order: converted from the accepted quotation and confirmed after a credit decision", async () => {
      const converted = await rpc("convert_quotation_to_order", { quotation_id: ids.quotation, quotation_revision: 1,
        promised_date: today, warehouse_id: ids.warehouse, ship_to: { address: "Slice customer site" } }, quotationVersion);
      order = converted.entity;
      assert.equal(order.status, "draft");
      assert.equal(order.source_quotation_id, ids.quotation);
      assert.equal(order.grand_total, "600.000000");
      orderLine = order.lines[0].id;
      const confirmed = await rpc("transition_operational_document",
        { document_type: "sales_order", document_id: order.id, action: "confirm" }, order.version);
      assert.equal(confirmed.entity.status, "confirmed");
      order = confirmed.entity;
      await system();
      assert.equal(await value("select status from sales.quotations where id=$1", [ids.quotation]), "converted");
      assert.ok(await value("select exists(select 1 from sales.credit_decisions where sales_order_id=$1)", [order.id]));
    });

    await step("reservation: the confirmed order reserves its stock", async () => {
      await seller();
      const reserved = await rpc("reserve_sales_order_stock", { sales_order_id: order.id,
        expires_at: new Date(Date.now() + 86400000).toISOString(),
        lines: [{ sales_order_line_id: orderLine, requested_base_quantity: "4" }] }, order.version);
      order = reserved.entity ?? order;
      await system();
      const balance = await one("select on_hand_quantity::text, allocated_quantity::text from inventory.stock_balances where id=$1", [ids.balance]);
      assert.deepEqual(balance, { on_hand_quantity: "10.000000", allocated_quantity: "4.000000" });
    });

    await step("delivery: posted against the reservation, stock and cost of sales move", async () => {
      await seller();
      const submitted = await saveAndSubmit("upsert_delivery", "delivery", { id: ids.delivery, customer_id: ids.customer,
        document_date: today, due_date: today, currency_code: "LKR", sales_order_id: order.id, warehouse_id: ids.warehouse,
        lines: [{ line_id: ids.deliveryLine, sales_order_line_id: orderLine, base_quantity: "4" }] });
      const posted = await rpc("post_delivery", { document_id: ids.delivery }, submitted.entity.version);
      assert.equal(posted.entity.status, "posted");
      await system();
      const balance = await one("select on_hand_quantity::text, allocated_quantity::text from inventory.stock_balances where id=$1", [ids.balance]);
      assert.deepEqual(balance, { on_hand_quantity: "6.000000", allocated_quantity: "0.000000" });
      assert.equal(await value("select carrying_value::text from inventory.stock_valuations where stock_balance_id=$1", [ids.balance]), "360.000000");
      assert.equal(await value("select delivered_quantity::text from sales.sales_order_lines where id=$1", [orderLine]), "4.000000");
      assert.deepEqual(await journalFor(ids.delivery), { "SLICE-COGS": [240, 0], "SLICE-INVENTORY": [0, 240] });
    });

    await step("invoice: posted from the delivered lines, one receivable, cannot post twice", async () => {
      await seller();
      const dueDate = await value("select ($1::date+30)::text", [today]);
      const submitted = await saveAndSubmit("upsert_sales_invoice", "sales_invoice", { id: ids.invoice, customer_id: ids.customer,
        document_date: today, due_date: dueDate, currency_code: "LKR",
        lines: [{ line_id: ids.invoiceLine, delivery_line_id: ids.deliveryLine, base_quantity: "4" }] });
      const command = randomUUID(), key = randomUUID();
      const posted = await rpc("post_sales_invoice", { document_id: ids.invoice }, submitted.entity.version, command, key);
      assert.equal(posted.entity.status, "posted");
      assert.deepEqual(await rpc("post_sales_invoice", { document_id: ids.invoice }, submitted.entity.version, command, key), posted,
        "a retry of the same command returns the original receipt");
      await refuses("a new post command for the posted invoice is refused", null,
        () => rpc("post_sales_invoice", { document_id: ids.invoice }, posted.entity.version));
      await system();
      assert.equal(await value("select count(*)::int from finance.journal_entries where source_id=$1", [ids.invoice]), 1);
      assert.equal(await value("select original_amount::text from finance.open_items where source_id=$1", [ids.invoice]), "600.000000");
      assert.deepEqual(await journalFor(ids.invoice), { "SLICE-RECEIVABLE_CONTROL": [600, 0], "SLICE-REVENUE": [0, 600] });
      assert.equal(Number(await value("select sales.flow_order_uninvoiced($1,$2)", [tenant, order.id])), 0);
    });

    await step("receipt: posted to the bank and allocated, the invoice is settled", async () => {
      await seller();
      const submitted = await saveAndSubmit("upsert_customer_receipt", "customer_receipt", { id: ids.receipt,
        customer_id: ids.customer, document_date: today, due_date: today, currency_code: "LKR", cash_bank_account_id: ids.bank,
        amount: "600", external_reference: "SLICE-RECEIPT-1" });
      const posted = await rpc("post_customer_receipt", { document_id: ids.receipt }, submitted.entity.version);
      assert.equal(posted.entity.status, "posted");
      await system();
      const receiptItem = await value("select id from finance.open_items where source_id=$1", [ids.receipt]);
      const invoiceItem = await value("select id from finance.open_items where source_id=$1", [ids.invoice]);
      await seller();
      const tomorrow = await value("select ($1::date + 1)::text", [today]);
      await refuses("future allocations stay blocked", "22023", () => rpc("allocate_customer_receipt",
        { source_open_item_id: receiptItem, posting_date: tomorrow,
          allocations: [{ target_open_item_id: invoiceItem, source_amount: "600", transaction_amount: "600" }] }));
      await rpc("allocate_customer_receipt", { source_open_item_id: receiptItem, posting_date: today,
        allocations: [{ target_open_item_id: invoiceItem, source_amount: "600", transaction_amount: "600" }] });
      await system();
      assert.equal(Number((await value("select finance.flow_residual($1,$2)", [tenant, invoiceItem])).amount), 0);
      assert.equal(Number((await value("select finance.flow_residual($1,$2)", [tenant, receiptItem])).amount), 0);
      assert.deepEqual(await journalFor(ids.receipt), { "SLICE-CASH": [600, 0], "SLICE-RECEIVABLE_CONTROL": [0, 600] });
      assert.equal(await value(`select due_exposure::text from sales.customer_credit_exposures
        where tenant_id=$1 and customer_id=$2`, [tenant, ids.customer]), "0.000000");
    });

    await step("ledger: every journal of the slice balances", async () => {
      await system();
      const totals = await one(`select count(distinct j.id)::int entries, sum(l.base_debit)::text debit, sum(l.base_credit)::text credit
        from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id=j.id where j.tenant_id=$1`, [tenant]);
      assert.equal(totals.entries, 3);
      assert.equal(totals.debit, totals.credit);
    });
  } finally {
    console.log(JSON.stringify({ slice: "order-to-cash", installedState: true, pendingCandidates: pending.length, steps }));
    await db.exec("rollback").catch(() => {});
    await db.close();
  }
});
