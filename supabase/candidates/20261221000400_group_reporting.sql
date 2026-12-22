-- The desktop selector and command menu use the same role scopes as the RPCs.
-- Keep the existing general setup views available for administrative workflows.
create function api.workspace_locations(p_tenant_id uuid, p_legal_entity_id uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  with allowed as materialized (
    select distinct a.legal_entity_id, a.branch_id
    from core.memberships m
    join core.role_assignments a on (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
    join core.roles r on (r.tenant_id,r.id)=(a.tenant_id,a.role_id)
    join core.tenants t on t.id=m.tenant_id and t.status in ('active','trial')
    where m.tenant_id=p_tenant_id and m.user_id=auth.uid() and m.status='active'
      and core.is_tenant_member(p_tenant_id)
      and exists (select 1 from core.role_permissions rp join core.permissions p on p.code=rp.permission_code
        where rp.tenant_id=r.tenant_id and rp.role_id=r.id
          and core.organization_permission_in_scope(p_tenant_id,p.code)
          and core.organization_role_permits(r.code,r.requires_mfa,p.code,p.privileged))
  ), visible as (
    select e.id,e.tenant_id,e.name,e.code,e.timezone,e.status,e.currency_code
    from core.legal_entities e
    where e.tenant_id=p_tenant_id and e.status='active'
      and exists (select 1 from allowed a where (a.legal_entity_id is null or a.legal_entity_id=e.id)
        and (a.branch_id is null or exists(select 1 from core.branches b where b.tenant_id=e.tenant_id
          and b.legal_entity_id=e.id and b.id=a.branch_id and b.status='active')))
  )
  select coalesce(case when p_legal_entity_id is null then
    (select jsonb_agg(to_jsonb(v) order by v.name,v.id) from visible v)
  else
    (select jsonb_agg(jsonb_build_object('id',b.id,'tenant_id',b.tenant_id,'name',b.name,'code',b.code,
        'status',b.status,'timezone',b.timezone,'legal_entity_id',b.legal_entity_id) order by b.name,b.id)
     from visible v join core.branches b on (b.tenant_id,b.legal_entity_id)=(v.tenant_id,v.id)
     where v.id=p_legal_entity_id and b.status='active'
       and exists(select 1 from allowed a where (a.legal_entity_id is null or a.legal_entity_id=v.id)
         and (a.branch_id is null or a.branch_id=b.id)))
  end,'[]'::jsonb);
$$;

create function api.workspace_access(p_tenant_id uuid, p_legal_entity_id uuid, p_branch_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare permissions jsonb; access_revision text;
begin
  if not core.is_tenant_member(p_tenant_id)
    or not exists(select 1 from core.tenants where id=p_tenant_id and status in ('active','trial'))
    or (p_legal_entity_id is not null and not exists(select 1 from core.legal_entities
       where tenant_id=p_tenant_id and id=p_legal_entity_id and status='active'))
    or (p_branch_id is not null and not exists(select 1 from core.branches where tenant_id=p_tenant_id
       and legal_entity_id=p_legal_entity_id and id=p_branch_id and status='active')) then
    raise exception using errcode='42501',message='WORKSPACE_SCOPE_REQUIRED';
  end if;
  select coalesce(jsonb_agg(permission_code order by permission_code),'[]'::jsonb) into permissions
  from core.list_capabilities(p_tenant_id)
  where core.has_permission(p_tenant_id,permission_code,p_legal_entity_id,p_branch_id)
    and (permission_code <> 'finance.payments.review' or
      finance.payment_permission(p_tenant_id,p_legal_entity_id,p_branch_id,permission_code));
  if permissions='[]'::jsonb and p_legal_entity_id is not null then
    raise exception using errcode='42501',message='WORKSPACE_SCOPE_REQUIRED';
  end if;
  -- A change outside the currently selected branch must also invalidate cached
  -- location lists. This is a cache validator only. Never authorize by it.
  select md5(jsonb_agg(jsonb_build_array(a.role_id,a.legal_entity_id,a.branch_id,rp.permission_code)
    order by a.role_id,a.legal_entity_id,a.branch_id,rp.permission_code)::text)
    into access_revision
    from core.memberships m
    join core.role_assignments a on (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
    join core.role_permissions rp on (rp.tenant_id,rp.role_id)=(a.tenant_id,a.role_id)
    where m.tenant_id=p_tenant_id and m.user_id=auth.uid() and m.status='active';
  return jsonb_build_object('permissions',permissions,'revision',access_revision,'business_date',case when p_legal_entity_id is not null
    then core.legal_entity_business_date(p_tenant_id,p_legal_entity_id) end);
end
$$;

-- A balance read must never require authority to prepare a supplier payment.
insert into core.permissions(code,module,description,privileged) values
  ('finance.balances.view','company_reporting','Read dated customer and supplier balances across a company.',true);
-- Existing owners need an explicit grant to delegate the new permission.
-- Keep it outside department templates that add an entire module.
insert into core.role_permissions(tenant_id,role_id,permission_code)
select tenant_id,id,'finance.balances.view' from core.roles
where code='tenant_owner' and is_system on conflict do nothing;
create index financial_reports_comparison on finance.financial_reports
  (tenant_id,legal_entity_id,as_of,generated_at desc,id desc) where kind='profit_loss';

create function api.compare_company_reports(p_tenant_id uuid,p_as_of date,p_company_ids uuid[])
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
  company record;
  branch uuid;
  statement jsonb;
  balances jsonb;
  result jsonb := '[]';
  can_read boolean;
begin
  if p_as_of is null or not isfinite(p_as_of) or p_company_ids is null
    or cardinality(p_company_ids) not between 1 and 12
    or array_ndims(p_company_ids)<>1 or array_position(p_company_ids,null) is not null then
    raise exception using errcode='22023',message='COMPARISON_SELECTION_INVALID';
  end if;
  for company in
    select e.id,e.name,e.currency_code from core.legal_entities e
    where e.tenant_id=p_tenant_id and e.id=any(p_company_ids) and e.status='active'
    order by array_position(p_company_ids,e.id)
  loop
    perform core.wave3_require_scope(p_tenant_id,'finance.view',company.id,null);
    select id into branch from core.branches where tenant_id=p_tenant_id and legal_entity_id=company.id
      and status='active' order by id limit 1;
    if branch is null then raise exception using errcode='42501',message='COMPARISON_SCOPE_REQUIRED';end if;
    perform core.wave3_require_scope(p_tenant_id,'finance.view',company.id,branch);
    if p_as_of>core.legal_entity_business_date(p_tenant_id,company.id) then
      raise exception using errcode='22023',message='FUTURE_POSTING_DATE';
    end if;
    select r.summary into statement from finance.financial_reports r
      where r.tenant_id=p_tenant_id and r.legal_entity_id=company.id and r.kind='profit_loss'
        and r.as_of=p_as_of
      order by r.generated_at desc,r.id desc limit 1;
    can_read := core.has_permission(p_tenant_id,'finance.balances.view',company.id,null)
      and not exists(select 1 from core.branches b where b.tenant_id=p_tenant_id and b.legal_entity_id=company.id
        and not core.has_permission(p_tenant_id,'finance.balances.view',company.id,b.id));
    balances := null;
    if can_read then
      select coalesce(jsonb_agg(to_jsonb(lines) order by lines.currency_code,lines.kind),'[]') into balances
      from (select o.kind,o.currency_code,
        sum((finance.flow_residual(o.tenant_id,o.id,p_as_of)->>'amount')::numeric)::text amount
        from finance.open_items o where o.tenant_id=p_tenant_id and o.legal_entity_id=company.id
          and o.posting_date<=p_as_of group by o.kind,o.currency_code) lines;
    end if;
    result := result || jsonb_build_array(jsonb_build_object('company_id',company.id,
      'name',company.name,'currency',company.currency_code,'branch_id',branch,
      'as_of',p_as_of,'statement',statement,'balances',balances));
  end loop;
  if jsonb_array_length(result)<>(select count(distinct id) from unnest(p_company_ids) id) then
    raise exception using errcode='42501',message='COMPARISON_SCOPE_REQUIRED';
  end if;
  return result;
end
$$;

revoke all on function api.workspace_locations(uuid,uuid),api.workspace_access(uuid,uuid,uuid),
  api.compare_company_reports(uuid,date,uuid[]) from public,anon,service_role;
grant execute on function api.workspace_locations(uuid,uuid),api.workspace_access(uuid,uuid,uuid),
  api.compare_company_reports(uuid,date,uuid[]) to authenticated;
notify pgrst, 'reload schema';
