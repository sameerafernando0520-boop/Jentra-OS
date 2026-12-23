// Phase 5 second slice (docs/development/next-release-plan.md): requisition →
// purchase order → partial receipt → supplier bill → payment → return, then a
// transfer, a stock count, a lot-tracked line, landed cost and a valuation
// report reconciled to the ledger, on the installed state. Applies the tracked
// migrations, then every pending candidate, as the next hosted install would.
// Each step runs through its client RPC as an AAL2 user; approvals come from a
// second user, and every posting command is retried (same receipt) and re-sent
// as a new command (refused). A step that fails marks the later steps as
// blocked. Master data is seeded directly, as the order-to-cash slice does.
// Synthetic data only; no hosted database, credentials or account is touched.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import test from "node:test";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { exercisePaymentPolicy } from "./supplier_payment_policy.assertions.mjs";
import { exerciseAssetSource } from "./asset_sources.assertions.mjs";

const states = ["draft", "submitted", "approved", "rejected", "posted", "settled", "fulfilled", "closed", "cancelled", "reversed"];
const approvalFlow = extra => ({
  states,
  transitions: [["draft", "submitted"], ["submitted", "approved"], ["submitted", "rejected"], ["rejected", "draft"],
    ["draft", "cancelled"], ["submitted", "cancelled"], ...extra.transitions],
  posting_transitions: extra.posting,
  requires_approval: true,
});
const workflows = {
  purchase_requisition: approvalFlow({ transitions: [], posting: [["submitted", "draft"]] }),
  purchase_order: approvalFlow({ transitions: [["approved", "cancelled"]], posting: [["submitted", "draft"]] }),
  payment_proposal: approvalFlow({ transitions: [["approved", "cancelled"]],
    posting: [["submitted", "draft"], ["approved", "draft"], ["approved", "posted"]] }),
  stock_count: approvalFlow({ transitions: [["approved", "posted"]], posting: [["submitted", "draft"], ["approved", "draft"]] }),
};
const accountTypes = {
  inventory: ["asset", "debit"], grni: ["liability", "credit"], payable: ["liability", "credit"], input_tax: ["asset", "debit"],
  cash: ["asset", "debit"], price_variance: ["expense", "debit"], count_variance: ["expense", "debit"],
  freight_expense: ["expense", "debit"], landed_variance: ["expense", "debit"],
};
const sequences = ["purchase_requisition", "purchase_order", "goods_receipt", "supplier_bill", "payment_proposal",
  "supplier_payment", "purchase_return", "stock_count", "journal_entry"];

test("Phase 5 procure-to-pay and inventory slice on the installed state", async t => {
  const { migrations, candidates, tracked, pending } = await pendingInstall();
  const db = await openIsolatedDatabase();
  const one = async (sql, args = []) => (await db.query(sql, args)).rows[0];
  const value = async (sql, args = []) => Object.values(await one(sql, args))[0];
  const ids = Object.fromEntries(["buyer", "approver", "buyerSession", "approverSession", "approverMembership", "approverRole",
    "supplier", "unit", "plain", "lotted", "main", "second", "bank", "requisition", "plainRequest", "lotRequest", "order",
    "plainOrder", "lotOrder", "receipt", "plainReceipt", "lotReceipt", "bill", "plainBill", "lotBill", "payment", "return",
    "returnLine", "transfer", "count", "landed", "valuation"].map(key => [key, randomUUID()]));
  const steps = [];
  let blocked = null;
  const step = (name, work) => t.test(name, { skip: blocked ? "blocked by: " + blocked : false }, async () => {
    try { await work(); steps.push({ step: name, result: "passed" }); }
    catch (error) { blocked = name; steps.push({ step: name, result: "failed", error: error.message }); throw error; }
  });
  const actAs = async (user, session) => {
    await db.exec("reset role");
    await db.query("select set_config('request.jwt.claims',$1,true)",
      [JSON.stringify({ sub: user, role: "authenticated", aal: "aal2", session_id: session,
        amr: [{method:"totp",timestamp:Math.floor(Date.now()/1000)}] })]);
    await db.exec("set local role authenticated");
  };
  const refuses = async (label, code, work) => {
    await db.exec("savepoint slice_refusal");
    let error;
    try { await work(); } catch (caught) { error = caught; }
    await db.exec("rollback to savepoint slice_refusal; release savepoint slice_refusal");
    assert.ok(error, label + ": allowed");
    if (code) assert.equal(error.code, code, label + ": " + error.message);
    return error;
  };
  const buyer = () => actAs(ids.buyer, ids.buyerSession);
  const approver = () => actAs(ids.approver, ids.approverSession);
  const system = () => db.exec("reset role");
  let tenant, entity, branch, today, account = {};
  const rpc = (name, payload, version = null, command = randomUUID(), key = randomUUID()) =>
    value(`select api.${name}($1,$2,$3,$4,$5,now(),$6,$7)`, [tenant, entity, branch, command, key, payload, version]);
  // Posts once, replays the same command, then shows a new command for the same document is refused.
  const postOnce = async (label, name, payload, version) => {
    const command = randomUUID(), key = randomUUID();
    const posted = await rpc(name, payload, version, command, key);
    assert.deepEqual(await rpc(name, payload, version, command, key), posted, label + ": a retry returns the original receipt");
    await refuses(label + ": a new command for the same document is refused", null, () => rpc(name, payload, version));
    await refuses(label + ": a new command at the current version is refused", null,
      () => rpc(name, payload, posted.entity?.version ?? version));
    return posted;
  };
  const journalFor = (source, column = "j.source_id") => db.query(`select a.code, sum(l.base_debit)::text debit, sum(l.base_credit)::text credit
    from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id = j.id
    join finance.accounts a on a.id = l.account_id where ${column} = $1 group by a.code order by a.code`, [source])
    .then(result => Object.fromEntries(result.rows.map(row => [row.code, [Number(row.debit), Number(row.credit)]])));
  const journalCount = source => value("select count(*)::int from finance.journal_entries where source_id=$1", [source]);
  const balanceOf = code => value(`select coalesce(sum(l.base_debit-l.base_credit),0)::numeric from finance.journal_lines l
    where l.account_id=$1`, [account[code]]).then(Number);
  const stock = (product, warehouse) => one(`select b.on_hand_quantity::text quantity, v.carrying_value::text value
    from inventory.stock_balances b left join inventory.stock_valuations v on v.stock_balance_id=b.id
    where b.tenant_id=$1 and b.product_id=$2 and b.warehouse_id=$3`, [tenant, product, warehouse]);

  try {
    await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
    await allowLegacySelfServiceFixtures(db);
    await db.exec("begin");

    await step("fixture: tenant, approver, supplier, ledger, controls, period, sequences, workflows, products", async () => {
      for (const [user, session] of [[ids.buyer, ids.buyerSession], [ids.approver, ids.approverSession]]) {
        await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())", [user, user + "@slice.invalid"]);
        await db.query("insert into auth.sessions(id,user_id) values($1,$2)", [session, user]);
      }
      await buyer();
      ({ tenant_id: tenant, legal_entity_id: entity, branch_id: branch } = await value(`select api.bootstrap_tenant('Slice Supply',
        'slice-supply','Slice Supply Company','SSC','Head Office','HQ','Asia/Colombo','LKR',$1)`, [randomUUID()]));
      await system();
      today = await value("select core.legal_entity_business_date($1,$2)::text", [tenant, entity]);
      const by = ids.buyer;
      await db.query("insert into core.memberships(id,tenant_id,user_id,status) values($1,$2,$3,'active')",
        [ids.approverMembership, tenant, ids.approver]);
      await db.query("insert into core.roles(id,tenant_id,code,name,requires_mfa) values($1,$2,'slice_approver','Slice approver',true)",
        [ids.approverRole, tenant]);
      const approverCodes = ["workflow.approvals.decide", "procurement.requisitions.manage", "procurement.orders.manage",
        "finance.payments.manage", "inventory.cost.view"];
      const granted = await db.query(`insert into core.role_permissions(tenant_id,role_id,permission_code)
        select $1,$2,code from core.permissions where code = any($3) returning permission_code`, [tenant, ids.approverRole, approverCodes]);
      assert.equal(granted.rows.length, approverCodes.length, "every approver permission code exists");
      await db.query(`insert into core.role_assignments(tenant_id,membership_id,role_id,legal_entity_id,branch_id,created_by)
        values($1,$2,$3,$4,$5,$6)`, [tenant, ids.approverMembership, ids.approverRole, entity, branch, by]);
      await db.query(`insert into crm.parties(id,tenant_id,code,legal_name,display_name,kind,created_by,updated_by)
        values($1,$2,'SLICE-SUPPLIER','Slice Supplier (Pvt) Ltd','Slice Supplier','supplier',$3,$3)`, [ids.supplier, tenant, by]);
      for (const [code, [type, balance]] of Object.entries(accountTypes)) {
        account[code] = randomUUID();
        await db.query(`insert into finance.accounts(id,tenant_id,legal_entity_id,code,name,account_type,normal_balance,
          created_by,updated_by) values($1,$2,$3,$4,$5,$6,$7,$8,$8)`,
          [account[code], tenant, entity, "SLICE-" + code.toUpperCase(), code, type, balance, by]);
      }
      await db.query(`insert into finance.cash_bank_accounts(id,tenant_id,legal_entity_id,branch_id,code,name,account_kind,
        account_id,currency_code,created_by,updated_by) values($1,$2,$3,$4,'SLICE-BANK','Slice bank','bank',$5,'LKR',$6,$6)`,
        [ids.bank, tenant, entity, branch, account.cash, by]);
      await db.query(`insert into finance.fiscal_periods(id,tenant_id,legal_entity_id,name,start_date,end_date,created_by,updated_by)
        select $1,$2,$3,'Slice period',$4::date-1,$4::date+40,$5,$5 where not exists(select 1 from finance.fiscal_periods
        where tenant_id=$2 and legal_entity_id=$3 and $4::date between start_date and end_date)`, [randomUUID(), tenant, entity, today, by]);
      for (const type of sequences) {
        await db.query(`insert into core.document_sequences(tenant_id,legal_entity_id,branch_id,document_type,prefix,created_by,updated_by)
          values($1,$2,$3,$4,$5,$6,$6) on conflict do nothing`, [tenant, entity, branch, type, "PS" + sequences.indexOf(type) + "-", by]);
      }
      for (const [type, lifecycle] of Object.entries(workflows)) {
        const workflow = randomUUID();
        await db.query(`insert into workflow.workflow_definitions(id,tenant_id,legal_entity_id,document_type,name,status,lifecycle,
          created_by,updated_by) values($1,$2,$3,$4,$5,'active',$6,$7,$7)`, [workflow, tenant, entity, type, "Slice " + type, lifecycle, by]);
        await db.query(`insert into workflow.approval_matrix_steps(id,tenant_id,workflow_definition_id,role_id,step_order,created_by,updated_by)
          values($1,$2,$3,$4,1,$5,$5)`, [randomUUID(), tenant, workflow, ids.approverRole, by]);
      }
      await db.query(`insert into inventory.units(id,tenant_id,code,name,symbol,category,precision,created_by,updated_by)
        values($1,$2,'SLICE-EA','Each','ea','quantity',3,$3,$3)`, [ids.unit, tenant, by]);
      for (const [id, sku, mode] of [[ids.plain, "SLICE-VALVE", "none"], [ids.lotted, "SLICE-SEAL", "lot"]]) {
        await db.query(`insert into inventory.products(id,tenant_id,legal_entity_id,sku,name,kind,base_unit_id,tracking_mode,
          inventory_account_id,created_by,updated_by) values($1,$2,$3,$4,$4,'stocked',$5,$6,$7,$8,$8)`,
          [id, tenant, entity, sku, ids.unit, mode, account.inventory, by]);
      }
      for (const [id, code] of [[ids.main, "SLICE-MAIN"], [ids.second, "SLICE-SECOND"]]) {
        await db.query(`insert into core.warehouses(id,tenant_id,legal_entity_id,branch_id,code,name,created_by)
          values($1,$2,$3,$4,$5,$5,$6)`, [id, tenant, entity, branch, code, by]);
      }
      await buyer();
      await rpc("upsert_receipt_controls", { id: entity, grni_account_id: account.grni, expense_account_id: account.price_variance });
      await rpc("upsert_supplier_bill_controls", { id: entity, payable_account_id: account.payable,
        input_tax_account_id: account.input_tax, variance_account_id: account.price_variance, amount_tolerance: "0",
        price_percent_tolerance: "0" });
    });

    await step("requisition: submitted, refused to its author, approved by another user", async () => {
      await buyer();
      const needBy = await value("select ($1::date+14)::text", [today]);
      const line = (line_id, product_id, quantity, price) => ({ line_id, product_id, unit_id: ids.unit, description: "Slice item",
        quantity, estimated_unit_price: price, conversion_numerator: "1", conversion_denominator: "1" });
      const draft = await rpc("upsert_purchase_requisition", { id: ids.requisition, need_by: needBy, currency_code: "LKR",
        justification: "Phase 5 slice", lines: [line(ids.plainRequest, ids.plain, "10", "50"), line(ids.lotRequest, ids.lotted, "4", "25")] });
      const submitted = await rpc("transition_purchase_requisition", { document_id: ids.requisition, action: "submit" }, draft.entity.version);
      assert.equal(submitted.entity.status, "pending_approval");
      await refuses("the buyer cannot approve their own requisition", "42501", () => rpc("transition_purchase_requisition",
        { document_id: ids.requisition, decision: "approved" }, submitted.entity.version));
      await approver();
      const approved = await rpc("transition_purchase_requisition", { document_id: ids.requisition, decision: "approved" },
        submitted.entity.version);
      assert.equal(approved.entity.status, "approved");
      await system();
      assert.equal(await value("select count(*)::int from finance.journal_entries where tenant_id=$1", [tenant]), 0);
    });

    await step("purchase order: created from the requisition, refused to its author, approved by another user", async () => {
      await buyer();
      const promised = await value("select ($1::date+7)::text", [today]);
      const version = await value("select version from procurement.requisitions where id=$1", [ids.requisition]);
      const line = (line_id, source_line_id, quantity, unit_price) => ({ line_id, source_line_id, quantity, unit_price,
        discount_percent: "0", tax_definition_id: null });
      const draft = await rpc("upsert_purchase_order", { id: ids.order, source_requisition_id: ids.requisition,
        source_requisition_version: version, warehouse_id: ids.main, document_date: today, promised_date: promised,
        supplier_id: ids.supplier, currency_code: "LKR", exchange_rate: "1", rate_date: today, payment_terms: "30 days",
        delivery_terms: "Delivered", lines: [line(ids.plainOrder, ids.plainRequest, "10", "50"), line(ids.lotOrder, ids.lotRequest, "4", "25")] });
      assert.equal(draft.entity.total, "600.000000");
      const submitted = await rpc("transition_purchase_order", { document_id: ids.order, action: "submit" }, draft.entity.version);
      await refuses("the buyer cannot approve their own order", "42501", () => rpc("transition_purchase_order",
        { document_id: ids.order, decision: "approved" }, submitted.entity.version));
      await approver();
      const approved = await rpc("transition_purchase_order", { document_id: ids.order, decision: "approved" }, submitted.entity.version);
      assert.equal(approved.entity.status, "approved");
    });

    await step("receipt: partial, with a lot, stock and GRNI move once", async () => {
      await buyer();
      const version = await value("select version from procurement.purchase_orders where id=$1", [ids.order]);
      const receiptLine = (line_id, order_line_id, accepted, lot) => ({ line_id, order_line_id, accepted_quantity: accepted,
        rejected_quantity: "0", serial_codes: [], ...(lot ? { lot_code: lot } : {}) });
      await postOnce("receipt", "post_goods_receipt", { id: ids.receipt, order_id: ids.order, document_date: today,
        warehouse_id: ids.main, reference: "SLICE-DN-1", lines: [receiptLine(ids.plainReceipt, ids.plainOrder, "6"),
          receiptLine(ids.lotReceipt, ids.lotOrder, "2", "SLICE-LOT-1")] }, version);
      await system();
      assert.deepEqual(await stock(ids.plain, ids.main), { quantity: "6.000000", value: "300.000000" });
      assert.deepEqual(await stock(ids.lotted, ids.main), { quantity: "2.000000", value: "50.000000" });
      assert.equal(await value(`select l.on_hand_quantity::text from inventory.lot_balances l join inventory.lots o on o.id=l.lot_id
        where l.tenant_id=$1 and o.code='SLICE-LOT-1'`, [tenant]), "2.000000");
      assert.deepEqual(await db.query(`select id, received_quantity::text from procurement.purchase_order_lines where order_id=$1 order by quantity desc`,
        [ids.order]).then(r => r.rows.map(row => row.received_quantity)), ["6.000000", "2.000000"]);
      assert.equal(await journalCount(ids.receipt), 1);
      assert.deepEqual(await journalFor(ids.receipt), { "SLICE-GRNI": [0, 350], "SLICE-INVENTORY": [350, 0] });
    });

    await step("assets: capitalize an intact purchase receipt, reconcile and reverse the exact movement", async () => {
      await exerciseAssetSource({ db, value, buyer, approver, system, rpc, stock, refuses, tenant, entity,
        branch, ids, today, account, journalFor });
    });

    await step("supplier bill: matched to the receipt, one payable, cannot post twice", async () => {
      await buyer();
      const billLine = (line_id, receipt_line_id, quantity, unit_price) => ({ line_id, receipt_line_id, quantity, unit_price,
        discount_percent: "0", tax_definition_id: null });
      const draft = await rpc("upsert_supplier_bill", { id: ids.bill, supplier_id: ids.supplier, supplier_reference: "SLICE-INV-1",
        document_date: today, due_date: today, currency_code: "LKR", exchange_rate_id: null,
        lines: [billLine(ids.plainBill, ids.plainReceipt, "6", "50"), billLine(ids.lotBill, ids.lotReceipt, "2", "25")] });
      assert.equal(draft.entity.total, "350.000000");
      await postOnce("supplier bill", "post_supplier_bill", { document_id: ids.bill }, draft.entity.version);
      await system();
      assert.equal(await value("select count(*)::int from finance.open_items where source_id=$1", [ids.bill]), 1);
      assert.equal(await value("select original_amount::text from finance.open_items where source_id=$1", [ids.bill]), "350.000000");
      assert.equal(await journalCount(ids.bill), 1);
      assert.deepEqual(await journalFor(ids.bill), { "SLICE-GRNI": [350, 0], "SLICE-PAYABLE": [0, 350] });
      assert.deepEqual(await stock(ids.plain, ids.main), { quantity: "6.000000", value: "300.000000" }, "the bill does not add stock value");
    });

    await step("payment limits: net credits, dated FX, retroactive holds, independent review and transfer recovery", () =>
      exercisePaymentPolicy({ db, value, tenant, entity, branch, ids, today, actAs, buyer, approver, system, rpc, refuses, journalCount }));

    await step("payment: proposed, refused to its author, approved by another user, posted once", async () => {
      await buyer();
      const billItem = await value("select id from finance.open_items where source_id=$1", [ids.bill]);
      const draft = await rpc("upsert_payment_proposal", { id: ids.payment, supplier_id: ids.supplier, cash_bank_account_id: ids.bank,
        document_date: today, exchange_rate_id: null, lines: [{ open_item_id: billItem, amount: "350" }] });
      const submitted = await rpc("transition_payment_proposal", { document_id: ids.payment, action: "submit" }, draft.entity.version);
      await refuses("the buyer cannot approve their own payment", "42501", () => rpc("transition_payment_proposal",
        { document_id: ids.payment, decision: "approved" }, submitted.entity.version));
      await approver();
      const approved = await rpc("transition_payment_proposal", { document_id: ids.payment, decision: "approved" }, submitted.entity.version);
      await buyer();
      await postOnce("payment", "post_supplier_payment", { document_id: ids.payment, reference: "SLICE-TRANSFER-1" }, approved.entity.version);
      await system();
      assert.equal(Number((await value("select finance.flow_residual($1,$2)", [tenant, billItem])).amount), 0);
      assert.equal(await journalCount(ids.payment), 1);
      assert.deepEqual(await journalFor(ids.payment), { "SLICE-CASH": [0, 350], "SLICE-PAYABLE": [350, 0] });
    });

    await step("return: part of the billed stock goes back once and leaves a supplier credit", async () => {
      await buyer();
      await postOnce("purchase return", "post_purchase_return", { id: ids.return, source_kind: "bill", source_id: ids.bill,
        document_date: today, reason: "Damaged on inspection", reference: "SLICE-RET-1",
        lines: [{ line_id: ids.returnLine, source_line_id: ids.plainBill, quantity: "2", serial_ids: [] }] }, null);
      await system();
      assert.deepEqual(await stock(ids.plain, ids.main), { quantity: "4.000000", value: "200.000000" });
      assert.equal(await value("select original_amount::text from finance.open_items where source_id=$1", [ids.return]), "-100.000000");
      assert.equal(await journalCount(ids.return), 1);
      assert.deepEqual(await journalFor(ids.return), { "SLICE-INVENTORY": [0, 100], "SLICE-PAYABLE": [100, 0] });
    });

    await step("landed cost: freight on the untouched lot receipt is capitalised once", async () => {
      await buyer();
      const movementLine = await value("select id from inventory.stock_movement_lines where source_line_id=$1", [ids.lotReceipt]);
      const payload = { id: ids.landed, receipt_line_id: movementLine, amount: "30", document_date: today, reference: "SLICE-FREIGHT-1",
        reason: "Inbound freight", offset_account_id: account.freight_expense, variance_account_id: account.landed_variance };
      const preview = await value("select api.preview_inventory_value_adjustment($1,$2,$3,$4)", [tenant, entity, branch, payload]);
      assert.deepEqual([preview.inventory_amount, preview.variance_amount].map(Number), [30, 0], "all held: nothing to variance");
      await postOnce("landed cost", "post_inventory_value_adjustment", { ...payload, basis_hash: preview.basis_hash }, 0);
      await system();
      assert.deepEqual(await stock(ids.lotted, ids.main), { quantity: "2.000000", value: "80.000000" });
      // Value adjustment journals carry no document source; find them by the freight offset account.
      const landedJournals = await db.query(`select distinct journal_entry_id id from finance.journal_lines where account_id=$1`,
        [account.freight_expense]).then(r => r.rows.map(row => row.id));
      assert.equal(landedJournals.length, 1, "one journal for the adjustment");
      assert.deepEqual(await journalFor(landedJournals[0], "j.id"), { "SLICE-FREIGHT_EXPENSE": [0, 30], "SLICE-INVENTORY": [30, 0] });
      await buyer();
      await refuses("a returned or counted receipt needs review before landed cost", "55000", async () => {
        const plainLine = await value("select id from inventory.stock_movement_lines where source_line_id=$1", [ids.plainReceipt]);
        await value("select api.preview_inventory_value_adjustment($1,$2,$3,$4)", [tenant, entity, branch,
          { ...payload, id: randomUUID(), receipt_line_id: plainLine }]);
      });
    });

    await step("transfer: plain and lot stock move between warehouses at carrying cost", async () => {
      await buyer();
      const lot = await value("select id from inventory.lots where tenant_id=$1 and code='SLICE-LOT-1'", [tenant]);
      const transferLine = (product_id, lot_id) => ({ line_id: randomUUID(), product_id, unit_id: ids.unit, quantity: "1",
        conversion_numerator: "1", conversion_denominator: "1", lot_id, serial_ids: [] });
      await postOnce("transfer", "transfer_stock", { id: ids.transfer, operation: "immediate", document_date: today,
        reason: "Stock the second warehouse", reference: "SLICE-TR-1", source_warehouse_id: ids.main,
        destination_warehouse_id: ids.second, lines: [transferLine(ids.plain, null), transferLine(ids.lotted, lot)] }, null);
      await system();
      assert.deepEqual(await stock(ids.plain, ids.main), { quantity: "3.000000", value: "150.000000" });
      assert.deepEqual(await stock(ids.plain, ids.second), { quantity: "1.000000", value: "50.000000" });
      assert.deepEqual(await stock(ids.lotted, ids.second), { quantity: "1.000000", value: "40.000000" }, "landed freight travels with the lot");
      assert.equal(await value(`select on_hand_quantity::text from inventory.lot_balances where tenant_id=$1 and warehouse_id=$2
        and lot_id=$3`, [tenant, ids.second, lot]), "1.000000");
    });

    await step("count: a shortage is approved by another user and posted once", async () => {
      await buyer();
      const draft = await rpc("upsert_stock_count", { id: ids.count, warehouse_id: ids.main, document_date: today,
        reason: "Cycle count", offset_account_id: account.count_variance,
        lines: [{ line_id: randomUUID(), product_id: ids.plain, counted_quantity: "2", empty_unit_cost: "0" }] });
      const submitted = await rpc("transition_stock_count", { document_id: ids.count, action: "submit", reason: "Counted" }, draft.entity.version);
      await refuses("the counter cannot approve their own count", "42501", () => rpc("transition_stock_count",
        { document_id: ids.count, decision: "approved" }, submitted.entity.version));
      await approver();
      const approved = await rpc("transition_stock_count", { document_id: ids.count, decision: "approved" }, submitted.entity.version);
      await buyer();
      await postOnce("count adjustment", "post_stock_adjustment", { document_id: ids.count, action: "post", reason: "Post count" },
        approved.entity.version);
      await system();
      assert.deepEqual(await stock(ids.plain, ids.main), { quantity: "2.000000", value: "100.000000" });
      assert.equal(await value("select count(*)::int from finance.journal_entries where tenant_id=$1 and source_id=$2", [tenant, ids.count]), 1);
      assert.deepEqual(await journalFor(ids.count), { "SLICE-COUNT_VARIANCE": [50, 0], "SLICE-INVENTORY": [0, 50] });
    });

    await step("valuation: stock value equals the inventory ledger and GRNI is clear", async () => {
      await buyer();
      const report = await rpc("generate_inventory_valuation_report", { id: ids.valuation, as_of: today, account_ids: [account.inventory] }, 0);
      await system();
      const stockValue = Number(await value(`select sum(v.carrying_value) from inventory.stock_valuations v
        join inventory.stock_balances b on b.id=v.stock_balance_id where b.tenant_id=$1`, [tenant]));
      assert.equal(stockValue, 230);
      assert.equal(await balanceOf("inventory"), stockValue, "inventory ledger equals stock carrying value");
      assert.equal(await balanceOf("grni"), 0, "received and billed quantities clear GRNI");
      assert.equal(await balanceOf("payable"), 100, "only the return credit remains with the supplier");
      const summary = report.entity;
      assert.deepEqual([summary.gl_value, summary.inventory_value, summary.transit_value, summary.difference, summary.difference_count],
        ["230.000000", "230.000000", "0", "0.000000", 0], "the saved report agrees with the ledger");
      assert.equal(summary.stock_count, 4, "plain and lot balances in both warehouses");
    });

    await step("ledger: every journal of the slice balances", async () => {
      await system();
      const totals = await one(`select count(distinct j.id)::int entries, sum(l.base_debit)::text debit, sum(l.base_credit)::text credit
        from finance.journal_entries j join finance.journal_lines l on l.journal_entry_id=j.id where j.tenant_id=$1`, [tenant]);
      assert.equal(totals.entries, 6, "receipt, bill, payment, return, landed cost, count; a transfer within one entity posts none");
      assert.equal(totals.debit, totals.credit);
    });
  } finally {
    console.log(JSON.stringify({ slice: "procure-to-pay", installedState: true, pendingCandidates: pending.length, steps }));
    await db.exec("rollback").catch(() => {});
    await db.close();
  }
});
