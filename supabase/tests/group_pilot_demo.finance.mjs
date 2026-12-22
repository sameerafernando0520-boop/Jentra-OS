// Seed opening activity in the same accounting month for each company. Each
// payable has a balanced journal, as does the other branch's cash sale. The
// test itself submits, approves and records payments through authenticated RPCs.
import { randomUUID } from "node:crypto";

const lifecycle = {
  states: ["draft", "submitted", "approved", "rejected", "posted", "settled", "fulfilled",
    "closed", "cancelled", "reversed"],
  transitions: [["draft", "submitted"], ["submitted", "approved"], ["submitted", "rejected"],
    ["rejected", "draft"], ["draft", "cancelled"], ["submitted", "cancelled"], ["approved", "cancelled"]],
  posting_transitions: [["submitted", "draft"], ["approved", "draft"], ["approved", "posted"]],
  requires_approval: true,
};

export async function seedBooks({ query, value, tenant, actor, supplier, approverRole, date }, company) {
  const { entity, a, b, code, currency, amounts, revenue } = company;
  const accounts = {};
  for (const [name, type, balance] of [
    ["bank", "asset", "debit"], ["sales", "revenue", "credit"], ["expense", "expense", "debit"],
    ["payable", "liability", "credit"], ["tax", "asset", "debit"], ["variance", "expense", "debit"],
  ]) {
    accounts[name] = await value(`insert into finance.accounts
      (tenant_id,legal_entity_id,code,name,account_type,normal_balance,created_by,updated_by)
      values($1,$2,$3,$4,$5,$6,$7,$7) returning id`,
    [tenant, entity, code + "-" + name.toUpperCase(), name, type, balance, actor]);
  }
  const bank = await value(`insert into finance.cash_bank_accounts
    (tenant_id,legal_entity_id,branch_id,code,name,account_kind,account_id,currency_code,created_by,updated_by)
    values($1,$2,$3,$4,'Demo bank','bank',$5,$6,$7,$7) returning id`,
  [tenant, entity, a, code + "-BANK", accounts.bank, currency, actor]);
  await query(`insert into procurement.supplier_bill_controls
    (tenant_id,legal_entity_id,payable_account_id,input_tax_account_id,variance_account_id,updated_by)
    values($1,$2,$3,$4,$5,$6)`, [tenant, entity, accounts.payable, accounts.tax, accounts.variance, actor]);
  const period = await value(`insert into finance.fiscal_periods
    (tenant_id,legal_entity_id,name,start_date,end_date,created_by,updated_by)
    values($1,$2,'Demo month',date_trunc('month',$3::date),
      date_trunc('month',$3::date)+interval '1 month - 1 day',$4,$4) returning id`, [tenant, entity, date, actor]);
  for (const branch of [a, b]) {
    for (const document of ["journal_entry", "payment_proposal", "supplier_payment"]) {
      const prefix = code + (branch === a ? "A" : "B") + document[0].toUpperCase() + "-";
      await query(`insert into core.document_sequences
        (tenant_id,legal_entity_id,branch_id,document_type,prefix,created_by,updated_by)
        values($1,$2,$3,$4,$5,$6,$6) on conflict do nothing`, [tenant, entity, branch, document, prefix, actor]);
    }
  }
  const workflow = await value(`insert into workflow.workflow_definitions
    (tenant_id,legal_entity_id,document_type,name,status,lifecycle,created_by,updated_by)
    values($1,$2,'payment_proposal','Local decision','active',$3,$4,$4) returning id`,
  [tenant, entity, lifecycle, actor]);
  await query(`insert into workflow.approval_matrix_steps
    (tenant_id,workflow_definition_id,role_id,step_order,created_by,updated_by)
    values($1,$2,$3,1,$4,$4)`, [tenant, workflow, approverRole, actor]);

  const journal = (branch, debit, credit, amount, source) => value(`select finance.flow_post_journal(
    $1,jsonb_build_array(finance.flow_jline($2,$4,$4),finance.flow_jline($3,-$4::numeric,-$4::numeric)),
    'demo_activity',$5,gen_random_uuid(),gen_random_uuid())`, [{
    tenant_id: tenant, legal_entity_id: entity, branch_id: branch, document_date: date,
    currency_code: currency, base_currency_code: currency, exchange_rate: 1,
  }, debit, credit, amount, source]);
  await journal(b, accounts.bank, accounts.sales, revenue, randomUUID());
  const lines = [];
  for (const amount of amounts) {
    const source = randomUUID();
    const entry = await journal(a, accounts.expense, accounts.payable, amount, source);
    const item = await value(`insert into finance.open_items(
      tenant_id,legal_entity_id,branch_id,kind,party_id,source_type,source_id,document_number,
      currency_code,base_currency_code,exchange_rate,original_amount,original_base_amount,
      posting_date,due_date,journal_entry_id,request_id,command_id,correlation_id,created_by)
      values($1,$2,$3,'AP',$4,'demo_activity',$5,$6,$7,$7,1,$8,$8,$9,$9,$10,
        gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),$11) returning id`,
    [tenant, entity, a, supplier, source, code + "-" + (lines.length + 1), currency, amount, date, entry, actor]);
    lines.push({ open_item_id: item, amount: String(Math.abs(amount)) });
  }
  return { period, proposal: {
    id: randomUUID(), supplier_id: supplier, cash_bank_account_id: bank, document_date: date,
    exchange_rate_id: null, lines,
  } };
}
