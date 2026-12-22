// Exercise a real receipt in the purchase-to-pay slice. The transaction returns
// to the pre-capitalization state for the independent sales/return scenarios.
import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";

export async function exerciseAssetSource({
  db, value, buyer, approver, system, rpc, stock, refuses, tenant, entity, branch, ids, today, account, journalFor,
}) {
  await system();
  await db.exec("savepoint asset_source");
  await db.query(`insert into billing.plan_entitlements(plan_code,entitlement_code,enabled)
    select plan_code,'module.assets',true from billing.tenant_subscriptions where tenant_id=$1
    on conflict(plan_code,entitlement_code) do update set enabled=true`, [tenant]);
  await db.query(`insert into core.role_permissions(tenant_id,role_id,permission_code)
    select r.tenant_id,r.id,p.code from core.roles r cross join core.permissions p
    where r.tenant_id=$1 and r.code in ('tenant_owner','slice_approver') and p.module='assets'
    on conflict do nothing`,[tenant]);
  const [cost,accum,reserve] = [randomUUID(),randomUUID(),randomUUID()];
  for (const [id,code] of [[cost,"COST"],[accum,"ACCUM"],[reserve,"RESERVE"]]) {
    await db.query(`insert into finance.accounts(id,tenant_id,legal_entity_id,code,name,account_type,normal_balance,created_by,updated_by)
      values($1,$2,$3,$4,$4,'asset',$5,$6,$6)`,[id,tenant,entity,"ASSET-"+code,code==="COST"?"debit":"credit",ids.buyer]);
  }
  const read = () => value("select api.assets_pickers($1,$2,$3,'purchase_sources')",[tenant,entity,branch]);
  const act = (payload,version,command,key) => rpc("assets_command",payload,version,command,key);
  const location = randomUUID();
  await buyer();
  await act({action:"location",id:location,code:"LAB",name:"Test lab",reason:"Synthetic asset pilot"},0);
  const {items} = await read();
  assert.equal(items.length,1,"tracked lots are excluded");
  const line = items[0];
  assert.equal(line.cost,"300.000000");
  assert.equal(line.offset_account_id,account.inventory);
  const prepare = code => {
    const source = randomUUID();
    return {action:"opening",id:randomUUID(),proposal_id:randomUUID(),source_id:source,inventory_line_id:line.id,
      source_reference:[line.code,line.id,source].join(":").toUpperCase(),
      code,name:"Test equipment",ownership:"Company",currency_code:"LKR",in_service:today,location_id:location,custodian_id:null,
      cost:line.cost,opening_accumulated:"0",cost_components:[{code:line.code,name:line.name,amount:line.cost}],
      cost_account_id:cost,accumulated_account_id:accum,impairment_account_id:reserve,offset_account_id:line.offset_account_id,
      book:{residual:"0",remaining_months:3,method:"straight_line",convention:"in_service_month",
        rate_numerator:1,rate_denominator:1,precision:2,expense_account_id:account.count_variance},
      posting_date:today,reason:"Capitalize intact purchase"};
  };
  const form = prepare("INTACT");
  await refuses("unrelated ledger account","55000",()=>act({...form,offset_account_id:account.cash},0));
  await refuses("tampered cost","55000",()=>act({...form,cost:"1",cost_components:[{...form.cost_components[0],amount:"1"}]},0));
  await act(form,0);
  assert.equal((await read()).items.length,0);
  await refuses("cannot claim again","55000",()=>act(prepare("DUPLICATE"),0));
  const proposal = await value("select api.assets_detail($1,$2,$3,$4,'proposals')->'proposal'",[tenant,entity,branch,form.id]);
  const action = {id:form.id,proposal_id:form.proposal_id,digest:proposal.digest,reason:"Review exact evidence"};
  await refuses("independent reviewer required","42501",()=>act({...action,action:"approve"},1));
  await approver();
  await act({...action,action:"approve"},1);
  const post = {...action,action:"post"};
  await system();
  await db.exec("savepoint allocated");
  await db.query("update inventory.stock_balances set allocated_quantity=1 where tenant_id=$1 and product_id=$2",[tenant,ids.plain]);
  await buyer();
  await refuses("allocated stock remains in inventory","55000",()=>act(post,2));
  await db.exec("rollback to allocated");
  await buyer();
  const command = randomUUID(),key = randomUUID();
  const posted = await act(post,2,command,key);
  assert.deepEqual(await act(post,2,command,key),posted);
  await refuses("second post","40001",()=>act(post,2));
  await system();
  assert.deepEqual(await stock(ids.plain,ids.main),{quantity:"0.000000",value:"0.000000"});
  const effect = await value("select last_effect_id from assets.register where id=$1",[form.id]);
  assert.deepEqual(await journalFor(effect),{"ASSET-COST":[300,0],"SLICE-INVENTORY":[0,300]});
  const reverse = {action:"reverse",id:form.id,effect_id:effect,reason:"Undo intact asset"};
  await buyer();
  await act(reverse,3);
  assert.equal((await read()).items.length,0,"a reversed source remains owned");
  await system();
  assert.deepEqual(await stock(ids.plain,ids.main),{quantity:"6.000000",value:"300.000000"});
  await db.exec("rollback to asset_source; release savepoint asset_source");
}
