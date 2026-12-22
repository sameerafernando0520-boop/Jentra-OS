-- Complete the Sales business-date change along the settlement, stock and
-- reporting paths. Keep journal validation, payroll exceptions and ACLs intact.
-- Guard the exact pre-change bodies so upstream edits require a fresh review.
do $business_date$
declare
  target record;
  routine oid;
  original text;
  revised text;
  business_date text;
begin
  for target in select * from (values
    ('api.allocate_customer_receipt(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', 'b6fedee373364d21afce96494f6f8ae7', 'p_tenant_id,p_legal_entity_id'),
    ('api.allocate_supplier_credit(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', '7cb70100fa52d374f0407dd3e483b8f9', 'p_tenant_id,p_legal_entity_id'),
    ('api.post_inventory_value_adjustment(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', 'c279eae8395a45831831f0d597199deb', 'p_tenant_id,p_legal_entity_id'),
    ('api.post_purchase_return(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', 'a22582380d914ba8dfa4c6290c4ca589', 'p_tenant_id,p_legal_entity_id'),
    ('api.post_stock_adjustment(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', '71347ff1008590ea8bb05c67b72d44aa', 'p_tenant_id,p_legal_entity_id'),
    ('api.post_supplier_payment(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', '4416d3efc08a83c8945465603834fa42', 'p_tenant_id,p_legal_entity_id'),
    ('api.reverse_customer_allocation(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', '45415bfe356b0c4e60f6bf3cb63c9522', 'p_tenant_id,p_legal_entity_id'),
    ('api.reverse_supplier_allocation(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', 'dc247064fdfb31e7b4052771c4122eb2', 'p_tenant_id,p_legal_entity_id'),
    ('api.transfer_stock_without_negative_policy(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)', '15181aeb417c723289c74c01b3719972', 'p_tenant_id,p_legal_entity_id'),
    ('api.inventory_transfer_holdings(uuid,uuid,uuid,date,uuid)', 'a40ebc9a32b89547a7c7dc5ccbe7880a', 'p_tenant_id,p_legal_entity_id'),
    ('api.inventory_transfer_options(uuid,uuid,uuid,text,uuid,uuid,uuid,text)', '158d49fa18e04d6a53298ce613876203', 'p_tenant_id,p_legal_entity_id'),
    ('api.supplier_statement(uuid,uuid,uuid,uuid,text,date,integer[])', '70c883867fe2eeb37dd49ef81b09eaa3', 'p_tenant_id,p_legal_entity_id'),
    ('api.wave3_dashboard(uuid,uuid,uuid)', '9902f7237ea36f0fe1138464a71a3b4e', 'p_tenant_id,p_legal_entity_id'),
    ('finance.build_financial_statement(uuid,uuid,uuid,jsonb)', '6f1e5fc3122c35eeab6e8da7940bab45', 't,e'),
    ('inventory.count_normalize_unpartitioned(uuid,uuid,uuid,jsonb,jsonb)', 'e8d341d5a13d0f14279c8cb95331eaf2', 'p_tenant,p_entity'),
    ('inventory.disposition_normalize(uuid,uuid,uuid,jsonb,jsonb)', 'cbdff17c62a396bc1bdee17496523c48', 'p_tenant,p_entity'),
    ('inventory.landed_extension_basis(uuid,uuid,uuid,jsonb)', '500a0ddac956a5cf49ec2f96e9f16879', 't,e'),
    ('inventory.landed_extension_original_valuation_report(uuid,uuid,uuid,jsonb)', '96e2f6bab5bac1f71ca098d456a4a2e2', 't,e'),
    ('inventory.value_basis(uuid,uuid,uuid,jsonb)', 'f1268ce84dcea192b92d930ac0e6e51e', 'p_tenant,p_entity')
  ) as reviewed(signature, fingerprint, arguments)
  loop
    routine := to_regprocedure(target.signature);
    if (select md5(replace(prosrc,E'\r\n',E'\n')) from pg_proc where oid=routine)
        is distinct from target.fingerprint then
      raise exception 'Unreviewed business date routine %', target.signature;
    end if;
    original := pg_get_functiondef(routine);
    business_date := 'core.legal_entity_business_date(' || target.arguments || ')';
    revised := replace(original, $sql$(clock_timestamp() at time zone 'UTC')::date$sql$, business_date);
    revised := replace(revised, $sql$(statement_timestamp() at time zone 'UTC')::date$sql$, business_date);
    revised := replace(revised, $sql$(now() at time zone 'UTC')::date$sql$, business_date);
    revised := replace(revised, $sql$(cutoff at time zone 'UTC')::date$sql$,
      'core.legal_entity_business_date(p_tenant,p_entity,cutoff)');
    if original = revised then
      raise exception 'Missing business date expression in %', target.signature;
    end if;
    execute revised;
  end loop;
end
$business_date$;
