-- One intact, untracked stock line becomes one asset. Purchase receipts and
-- posted stock openings share the same inventory and journal authority.
-- Reserve the source identity only. A change to stock before posting blocks
-- the entire operation. An abandoned, never-posted proposal may be cancelled.
alter table assets.opening_sources add column inventory_line_id uuid,
  add foreign key(tenant_id,inventory_line_id) references inventory.stock_movement_lines(tenant_id,id);
create index opening_source_line on assets.opening_sources(tenant_id,inventory_line_id);

do $$
declare c text;
begin
  select pg_get_constraintdef(oid) into strict c from pg_constraint
    where conrelid='inventory.stock_movements'::regclass and conname='stock_movements_movement_kind_check';
  alter table inventory.stock_movements drop constraint stock_movements_movement_kind_check;
  execute 'alter table inventory.stock_movements add constraint stock_movements_movement_kind_check check ('
    ||substring(c from 7)||' or movement_kind in (''asset_capitalize'',''asset_reverse''))';
end $$;

create function assets.source_access(t uuid,e uuid,b uuid,purchase boolean)
returns boolean language sql stable security definer set search_path='' as $$
  select core.has_permission(t,'inventory.stock.view',e,b)
    and core.has_permission(t,'inventory.cost.view',e,b)
    and (not purchase or core.has_permission(t,'procurement.orders.view',e,b))
$$;

-- Match immutable receipts to stock attribution and to the original inventory
-- debit. Inventory valuation can include later landed charges or multiple
-- acquisitions. Such blended balances cannot establish an exact asset cost.
create function assets.source_options(t uuid,e uuid,b uuid,p_kind text,owner_id uuid default null)
returns table(id uuid,code text,name text,cost text,offset_account_id uuid,received date)
language sql stable security definer set search_path='' as $$
  select l.id,case when m.source_type='goods_receipt' then 'PURCHASE' else 'STOCK' end,
    left(concat_ws(' · ',coalesce(r.document_number,o.document_number),p.sku,w.code,l.base_quantity::text,p.name),160),
    l.base_value::text,p.inventory_account_id,l.posting_date
  from inventory.stock_movement_lines l
  join inventory.stock_movements m on m.id=l.stock_movement_id and m.tenant_id=t and m.legal_entity_id=e
    and m.branch_id=b and m.warehouse_id=l.warehouse_id
  join core.warehouses w on w.id=l.warehouse_id and w.tenant_id=t and w.legal_entity_id=e and w.branch_id=b and w.status='active'
  join inventory.products p on p.id=l.product_id and p.tenant_id=t and p.legal_entity_id=e and p.status='active'
    and p.kind='stocked' and p.tracking_mode='none'
  join inventory.stock_balances s on s.tenant_id=t and s.legal_entity_id=e and s.branch_id=b
    and s.product_id=p.id and s.warehouse_id=w.id and s.on_hand_quantity=l.base_quantity and s.allocated_quantity=0
  join inventory.stock_valuations v on v.tenant_id=t and v.legal_entity_id=e and v.branch_id=b
    and v.stock_balance_id=s.id and v.carrying_value=l.base_value
  left join procurement.goods_receipts r on m.source_type='goods_receipt' and r.tenant_id=t and r.legal_entity_id=e
    and r.branch_id=b and r.id=m.source_id and r.stock_movement_id=m.id
  left join inventory.stock_openings o on m.source_type='stock_opening' and o.tenant_id=t and o.legal_entity_id=e
    and o.branch_id=b and o.id=m.source_id and o.stock_movement_id=m.id and o.status='posted'
  join finance.journal_entries j on j.id=coalesce(r.journal_entry_id,o.journal_entry_id)
    and j.tenant_id=t and j.legal_entity_id=e and j.branch_id=b and j.status='posted'
  where l.tenant_id=t and l.legal_entity_id=e and l.branch_id=b and l.base_quantity>0 and l.base_value>0
    and l.lot_id is null and cardinality(l.serial_ids)=0
    and ((p_kind='purchase_sources' and r.id is not null) or (p_kind='stock_sources' and o.id is not null))
    and exists(select 1 from finance.journal_lines jl where jl.journal_entry_id=j.id
       and jl.account_id=p.inventory_account_id and jl.source_line_id=l.source_line_id and jl.base_debit=l.base_value)
    and exists(select 1 from inventory.receipt_provenance_positions pos
      join inventory.receipt_provenance_entries pe on pe.id=pos.entry_id and pe.tenant_id=t
      where pos.tenant_id=t and pos.product_id=p.id and pos.warehouse_id=w.id
        and pe.movement_line_id=l.id and pos.quantity=l.base_quantity)
    and not exists(select 1 from assets.opening_sources a join assets.register x on x.id=a.asset_id
       where a.tenant_id=t and a.inventory_line_id=l.id and a.asset_id is distinct from owner_id
         and (x.current_proposal_id is not null or exists(select 1 from assets.effects f
           where f.asset_id=x.id and f.kind='capitalize')))
$$;

-- Lock in the same order as receipts and stock counts, then read the latest
-- balance and provenance. Do not trust an account or a cost sent by a client.
create function assets.lock_source(t uuid,e uuid,b uuid,line uuid,d date)
returns inventory.stock_movement_lines language plpgsql security definer set search_path='' as $$
declare l inventory.stock_movement_lines%rowtype; bal uuid;
begin
  select * into l from inventory.stock_movement_lines
    where tenant_id=t and legal_entity_id=e and branch_id=b and id=line;
  if l.id is null or d is null or d<l.posting_date then
    raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';
  end if;
  perform finance.wave3_lock_open_period(t,e,d);
  perform pg_advisory_xact_lock(hashtextextended(t::text||':'||l.warehouse_id::text||':'||l.product_id::text,0));
  perform 1 from inventory.products where id=l.product_id for share;
  perform 1 from core.warehouses where id=l.warehouse_id for share;
  select id into bal from inventory.stock_balances where tenant_id=t and legal_entity_id=e and branch_id=b
    and warehouse_id=l.warehouse_id and product_id=l.product_id for update;
  perform 1 from inventory.stock_valuations where tenant_id=t and stock_balance_id=bal for update;
  if not found or exists(select 1 from inventory.stock_movement_lines x where x.tenant_id=t
     and x.warehouse_id=l.warehouse_id and x.product_id=l.product_id and x.posting_date>d) then
    raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';
  end if;
  return l;
end $$;

create function assets.check_source(t uuid,e uuid,b uuid,line uuid,owner_id uuid,d date,
    source uuid,ref text,components jsonb,cost numeric,accum numeric,offset_id uuid)
returns void language plpgsql security definer set search_path='' as $$
declare basis record; l inventory.stock_movement_lines%rowtype; typ text;
begin
  l:=assets.lock_source(t,e,b,line,d);
  select source_type into typ from inventory.stock_movements where id=l.stock_movement_id;
  if not assets.source_access(t,e,b,typ='goods_receipt') then
    raise exception using errcode='42501',message='ASSET_STOCK_ACCESS_REQUIRED';
  end if;
  select * into basis from assets.source_options(t,e,b,
    case when typ='goods_receipt' then 'purchase_sources' else 'stock_sources' end,owner_id) q where q.id=line;
  if basis.id is null or cost is distinct from basis.cost::numeric or accum is distinct from 0::numeric
    or offset_id is distinct from basis.offset_account_id
    or ref is distinct from upper(basis.code||':'||line::text||':'||source::text)
    or components is distinct from jsonb_build_array(jsonb_build_object('code',basis.code,'name',basis.name,'amount',basis.cost)) then
    raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';
  end if;
end $$;

create function assets.move_source(t uuid,e uuid,b uuid,asset uuid,d date,eff uuid,request uuid,cmd uuid,undo uuid)
returns void language plpgsql security definer set search_path='' as $$
declare
  src assets.opening_sources%rowtype; l inventory.stock_movement_lines%rowtype;
  line uuid; target uuid; movement uuid:=gen_random_uuid(); operation text;
  direction integer; balance_id uuid; offset_id uuid;
begin
  select inventory_line_id into line from assets.opening_sources where tenant_id=t and legal_entity_id=e and asset_id=asset;
  if line is null then return; end if;
  perform core.wave3_require_scope(t,'inventory.adjustments.post',e,b);
  select * into strict src from assets.opening_sources where asset_id=asset;
  select (data->>'offset_account_id')::uuid into strict offset_id from assets.proposals where asset_id=asset and kind='capitalize';
  if undo is null then
    perform assets.check_source(t,e,b,line,asset,d,src.id,src.source_reference,src.components,src.cost,src.opening_accumulated,offset_id);
    select * into strict l from inventory.stock_movement_lines where id=line;
    target:=line; direction:=-1; operation:='asset_capitalize';
  else
    l:=assets.lock_source(t,e,b,line,d);
    if not assets.source_access(t,e,b,src.components->0->>'code'='PURCHASE')
      or not exists(select 1 from inventory.products where id=l.product_id and inventory_account_id=offset_id
        and status='active' and tracking_mode='none')
      or not exists(select 1 from core.warehouses where id=l.warehouse_id and status='active') then
      raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';
    end if;
    select x.id into strict target from inventory.stock_movement_lines x join inventory.stock_movements m on m.id=x.stock_movement_id
      where x.tenant_id=t and m.source_id=undo and m.source_type='asset_capitalize' and x.original_movement_line_id=line;
    direction:=1; operation:='asset_reverse';
  end if;
  update inventory.stock_balances set on_hand_quantity=on_hand_quantity+direction*l.base_quantity,updated_by=auth.uid()
    where tenant_id=t and legal_entity_id=e and branch_id=b and warehouse_id=l.warehouse_id and product_id=l.product_id
      and allocated_quantity=0 and on_hand_quantity=case when undo is null then l.base_quantity else 0 end
    returning id into balance_id;
  if not found then raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';end if;
  update inventory.stock_valuations set carrying_value=carrying_value+direction*l.base_value,updated_by=auth.uid()
    where stock_balance_id=balance_id and carrying_value=case when undo is null then l.base_value else 0 end;
  if not found then raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';end if;
  insert into inventory.stock_movements(id,tenant_id,legal_entity_id,branch_id,source_type,source_id,warehouse_id,posting_date,
    movement_kind,request_id,command_id,correlation_id,created_by)
    values(movement,t,e,b,operation,eff,l.warehouse_id,d,operation,request,cmd,request,auth.uid());
  insert into inventory.stock_movement_lines(tenant_id,legal_entity_id,branch_id,stock_movement_id,warehouse_id,product_id,
    source_line_id,original_movement_line_id,base_quantity,base_value,posting_date,created_by)
    values(t,e,b,movement,l.warehouse_id,l.product_id,src.id,target,direction*l.base_quantity,direction*l.base_value,d,auth.uid());
end $$;

revoke all on function assets.source_access(uuid,uuid,uuid,boolean),
  assets.source_options(uuid,uuid,uuid,text,uuid),assets.lock_source(uuid,uuid,uuid,uuid,date),
  assets.check_source(uuid,uuid,uuid,uuid,uuid,date,uuid,text,jsonb,numeric,numeric,uuid),
  assets.move_source(uuid,uuid,uuid,uuid,date,uuid,uuid,uuid,uuid) from public,anon,authenticated,service_role;

-- Preserve all other workflow paths, grants and receipt contracts. Stop on an
-- unreviewed installed definition rather than replacing an unknown revision.
do $patch$
declare
  command regprocedure := 'api.assets_command(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)'::regprocedure;
  picker regprocedure := 'api.assets_pickers(uuid,uuid,uuid,text,uuid)'::regprocedure;
  authz regprocedure := 'api.assets_authorize(uuid,uuid,uuid,text)'::regprocedure;
  detail regprocedure := 'api.assets_detail(uuid,uuid,uuid,uuid,text,uuid)'::regprocedure;
  stmt text;
begin
  if exists(select 1 from pg_proc where (oid=command and md5(replace(prosrc,E'\r\n',E'\n'))<>'918bff72aaf47d1f013d002f03192244')
    or (oid=picker and md5(replace(prosrc,E'\r\n',E'\n'))<>'362b1b7c8db866bb6630037fa50291ed')
    or (oid=detail and md5(replace(prosrc,E'\r\n',E'\n'))<>'0cd0e082829529305b984f6350142b06')
    or (oid=authz and md5(replace(prosrc,E'\r\n',E'\n'))<>'ed5c60ffc35c62c5941705957ac1e132')) then
    raise exception 'Unreviewed asset command or picker';
  end if;
  -- Maintain the original detail wire shape. The source display and its
  -- immutable components carry the reference even for an older desktop.
  execute replace(pg_get_functiondef(detail),'to_jsonb(s)||',$a$(to_jsonb(s)-'inventory_line_id')||$a$);
  stmt:=replace(pg_get_functiondef(authz),
    $a$'procurement_provider',false,'stock_provider',false$a$,
    $a$'procurement_provider',assets.source_access(p_tenant_id,p_legal_entity_id,p_branch_id,true),
    'stock_provider',assets.source_access(p_tenant_id,p_legal_entity_id,p_branch_id,false)$a$);
  execute stmt;
  stmt:=replace(pg_get_functiondef(picker),$a$if p_kind='locations' then$a$,$a$
  if p_kind in('purchase_sources','stock_sources') then
    perform assets.require_access(p_tenant_id,p_legal_entity_id,p_branch_id,'assets.prepare',true);
    if not assets.source_access(p_tenant_id,p_legal_entity_id,p_branch_id,p_kind='purchase_sources') then
      raise exception using errcode='42501',message='ASSET_STOCK_ACCESS_REQUIRED';
    end if;
    select coalesce(jsonb_agg(to_jsonb(q) order by q.id),'[]') into items from (
      select * from assets.source_options(p_tenant_id,p_legal_entity_id,p_branch_id,p_kind)
        where p_after is null or id>p_after order by id limit 51
    ) q;
  elsif p_kind='locations' then$a$);
  execute stmt;
  stmt:=replace(pg_get_functiondef(command),$a$transfer_branch uuid;begin$a$,
    $a$transfer_branch uuid;stock_line uuid;begin$a$);
  stmt:=replace(stmt,$a$'source_id','source_reference','code'$a$,
    $a$'source_id','inventory_line_id','source_reference','code'$a$);
  stmt:=replace(stmt,$a$-- All original transfer authorities$a$,$a$
  if act='opening' and p_payload ? 'inventory_line_id' then
    stock_line:=(p_payload->>'inventory_line_id')::uuid;
    if stock_line is null then raise exception using errcode='22023',message='ASSET_SOURCE_UNAVAILABLE';end if;
  elsif act in('post','reverse') then
    select s.inventory_line_id into stock_line from assets.opening_sources s where s.asset_id=id
      and s.tenant_id=p_tenant_id and s.legal_entity_id=p_legal_entity_id and (
        (act='post' and exists(select 1 from assets.proposals z where z.id=(p_payload->>'proposal_id')::uuid and z.asset_id=id and z.kind='capitalize'))
        or (act='reverse' and exists(select 1 from assets.effects z where z.id=(p_payload->>'effect_id')::uuid and z.asset_id=id and z.kind='capitalize')));
  end if;
  if stock_line is not null then
    if not exists(select 1 from inventory.stock_movement_lines l join inventory.stock_movements m on m.id=l.stock_movement_id
      where l.id=stock_line and l.tenant_id=p_tenant_id and l.legal_entity_id=p_legal_entity_id and l.branch_id=p_branch_id
        and assets.source_access(p_tenant_id,p_legal_entity_id,p_branch_id,m.source_type='goods_receipt')) then
      raise exception using errcode='42501',message='ASSET_STOCK_ACCESS_REQUIRED';
    end if;
    if act<>'opening' then perform core.wave3_require_scope(p_tenant_id,'inventory.adjustments.post',p_legal_entity_id,p_branch_id);end if;
  end if;
  -- All original transfer authorities$a$);
  stmt:=replace(stmt,$a$perform pg_advisory_xact_lock(hashtextextended('assets.opening:'$a$,$a$
  if stock_line is not null then
    perform assets.check_source(p_tenant_id,p_legal_entity_id,p_branch_id,stock_line,null,posting,
      (p_payload->>'source_id')::uuid,source_reference,p_payload->'cost_components',cost,accum,(p_payload->>'offset_account_id')::uuid);
    if (p_payload->>'in_service')::date < (select l.posting_date from inventory.stock_movement_lines l where l.id=stock_line)
      or (p_payload->>'offset_account_id')::uuid in ((p_payload->>'cost_account_id')::uuid,
        (p_payload->>'accumulated_account_id')::uuid,(p_payload->>'impairment_account_id')::uuid) then
      raise exception using errcode='55000',message='ASSET_SOURCE_UNAVAILABLE';
    end if;
  elsif source_reference like 'PURCHASE:%' or source_reference like 'STOCK:%' then
    raise exception using errcode='22023',message='ASSET_SOURCE_UNAVAILABLE';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('assets.opening:'$a$);
  -- The revaluation surplus account remains equity.
  stmt:=replace(stmt,$a$offset_id,'equity',r.currency_code$a$,
    $a$offset_id,case when stock_line is null then 'equity' else 'asset' end,r.currency_code$a$);
  stmt:=replace(stmt,'components,reason,recorded_by)','components,reason,recorded_by,inventory_line_id)');
  stmt:=replace(stmt,$a$p_payload->'cost_components',reason,auth.uid());$a$,
    $a$p_payload->'cost_components',reason,auth.uid(),stock_line);$a$);
  stmt:=replace(stmt,$a$lines:=jsonb_build_array(jsonb_build_object('account_id',r.cost_account_id,'amount',cost::text$a$,$a$
     perform assets.move_source(p_tenant_id,p_legal_entity_id,p_branch_id,id,p.posting_date,effect,request,p_command_id,null);
     lines:=jsonb_build_array(jsonb_build_object('account_id',r.cost_account_id,'amount',cost::text$a$);
  stmt:=replace(stmt,$a$if original.journal_id is not null then$a$,$a$
   if original.kind='capitalize' then
    perform assets.move_source(p_tenant_id,p_legal_entity_id,p_branch_id,id,original.posting_date,effect,request,p_command_id,original.id);
   end if;
   if original.journal_id is not null then$a$);
  execute stmt;
end $patch$;
