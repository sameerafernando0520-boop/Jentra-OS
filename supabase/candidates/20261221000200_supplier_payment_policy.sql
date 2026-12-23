-- Supplier payments only. The local workflow, reservations, bank rate and journal
-- are authoritative as before. The group gate is additional and uses net cash.
-- The Finance department role includes every 'finance' permission, so these
-- sensitive grants deliberately live outside the default department bundle.
insert into core.permissions(code,module,description,privileged) values
 ('finance.payments.policy','payment_policy','Set group supplier payment limits and approve dated conversion rates.',true),
 ('finance.payments.limit','payment_policy','Lower the supplier payment limit for a company.',true),
 ('finance.payments.review','payment_policy','Delegate or review above-limit supplier payments with a named head-office role.',true);

-- Existing and new tenant owners have the same authority to delegate via
-- Company & access. A system role cannot authorize a payment decision.
insert into core.role_permissions(tenant_id,role_id,permission_code)
select r.tenant_id,r.id,p.code from core.roles r cross join core.permissions p
where r.code='tenant_owner' and r.is_system and p.module='payment_policy'
on conflict do nothing;

create table finance.payment_policies(
 tenant_id uuid primary key references core.tenants(id),
 currency_code text not null references core.currencies(code),
 maximum numeric(20,6) not null check(maximum>=0),
 version bigint not null check(version>0)
);
create table finance.payment_company_limits(
 tenant_id uuid not null references finance.payment_policies(tenant_id),
 legal_entity_id uuid not null,
 maximum numeric(20,6) not null check(maximum>=0),
 primary key(tenant_id,legal_entity_id),
 foreign key(tenant_id,legal_entity_id) references core.legal_entities(tenant_id,id)
);
create table finance.payment_policy_rates(
 tenant_id uuid not null references finance.payment_policies(tenant_id),
 currency_code text not null references core.currencies(code),
 effective_date date not null, rate numeric(20,10) not null check(rate>0),
 version bigint not null, approved_by uuid not null references auth.users(id),
 approved_at timestamptz not null default clock_timestamp(),
 primary key(tenant_id,version)
);
create index payment_policy_rate_lookup on finance.payment_policy_rates
 (tenant_id,currency_code,effective_date desc,version desc);
create trigger immutable before update or delete on finance.payment_policy_rates
 for each row execute function workflow.reject_history_mutation();

-- The submission fixes its FX rate. Only the limit is re-evaluated when a rule
-- changes. A recall starts a new submission. Prior commands remain in audit.events.
create table finance.payment_checks(
 tenant_id uuid not null, proposal_id uuid primary key,
 rate_version bigint, revision bigint not null default 1,
 decision text check(decision in ('approved','rejected')),
 decision_by uuid references auth.users(id), decided_at timestamptz, note text,
 decision_version bigint, sent_reference text, sent_by uuid references auth.users(id),
 sent_at timestamptz, final_snapshot jsonb,
 foreign key(tenant_id,proposal_id) references procurement.payment_proposals(tenant_id,id),
 foreign key(tenant_id,rate_version) references finance.payment_policy_rates(tenant_id,version)
);
do $$ declare t text; begin
 foreach t in array array['payment_policies','payment_company_limits','payment_policy_rates','payment_checks'] loop
  execute format('alter table finance.%I enable row level security',t);
  execute format('alter table finance.%I force row level security',t);
  execute format('revoke all on finance.%I from public,anon,authenticated',t);
 end loop;
end $$;

create function finance.payment_reviewer_active(t uuid,actor uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select exists(
   select 1 from core.memberships m
   join core.role_assignments a on (a.tenant_id,a.membership_id)=(m.tenant_id,m.id)
   join core.roles r on (r.tenant_id,r.id)=(a.tenant_id,a.role_id)
   join core.role_permissions rp on (rp.tenant_id,rp.role_id)=(r.tenant_id,r.id)
   where m.tenant_id=t and m.user_id=actor and m.status='active'
     and not r.is_system and r.requires_mfa and r.code<>'tenant_owner'
     and a.legal_entity_id is null and a.branch_id is null
     and rp.permission_code='finance.payments.review'
 );
$$;

create function finance.payment_permission(t uuid,e uuid,b uuid,permission text)
returns boolean language sql stable security definer set search_path='' as $$
 select core.session_has_mfa()
   and (permission<>'finance.payments.review' or finance.payment_reviewer_active(t,auth.uid()))
   and core.has_permission(t,permission,e,b)
   and core.has_permission(t,permission,case when permission='finance.payments.limit' then e end,null);
$$;

create function finance.payment_rate_version(t uuid,c text,d date)
returns bigint language sql stable security definer set search_path='' as $$
 select r.version from finance.payment_policy_rates r
 where r.tenant_id=t and r.currency_code=c and r.effective_date<=d
 order by r.effective_date desc,r.version desc limit 1;
$$;

create function finance.payment_assessment(p procurement.payment_proposals)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 g finance.payment_policies%rowtype; a finance.payment_checks%rowtype;
 r finance.payment_policy_rates%rowtype; effective numeric; comparison numeric; local_limit numeric;
 stage text; required boolean; native boolean;
begin
 select * into a from finance.payment_checks where proposal_id=p.id;
 if p.status='posted' then return a.final_snapshot; end if;
 if p.status in ('cancelled','rejected') then return null; end if;
 select * into g from finance.payment_policies where tenant_id=p.tenant_id;
 if g.tenant_id is null and a.sent_reference is null then return null; end if;
 select maximum into local_limit from finance.payment_company_limits
 where tenant_id=p.tenant_id and legal_entity_id=p.legal_entity_id;
 effective:=least(g.maximum,local_limit);
 native:=p.currency_code=g.currency_code;
 if native then
  r.rate:=1; r.effective_date:=p.document_date;
 elsif g.tenant_id is not null then
  select * into r from finance.payment_policy_rates
  where tenant_id=p.tenant_id and version=case when p.status='draft'
    then finance.payment_rate_version(p.tenant_id,p.currency_code,p.document_date) else a.rate_version end;
 end if;
 -- No binary floats or rounding down at the boundary. The normalized proposal
 -- total already subtracts the actual supplier credits applied to its bills.
 comparison:=p.total*r.rate;
 required:=coalesce(comparison>effective,false);
 stage:=case
   when g.tenant_id is not null and comparison is null then 'rate_required'
   when p.status<>'approved' then 'local'
   when a.decision='rejected' and a.sent_reference is null then 'rejected'
   when a.decision='rejected' then 'head_office'
   when required and (a.decision is distinct from 'approved'
     or not finance.payment_reviewer_active(p.tenant_id,a.decision_by)) then 'head_office'
   else 'ready' end;
 return jsonb_build_object(
  'stage',stage,'required',required,'currency',g.currency_code,'version',coalesce(g.version,0),
  'maximum',g.maximum::text,'company_limit',local_limit::text,'limit',effective::text,
  'amount',trim_scale(comparison)::text,'rate',trim_scale(r.rate)::text,
  'rate_date',r.effective_date,'rate_version',r.version,
  'revision',coalesce(a.revision,0),'decision',a.decision,'decision_version',a.decision_version,
  'decided_at',a.decided_at,'note',a.note,'sent_reference',a.sent_reference,'sent_at',a.sent_at,
  'company',(select name from core.legal_entities where id=p.legal_entity_id),
  'branch',(select name from core.branches where id=p.branch_id),
  'supplier',(select display_name from crm.parties where tenant_id=p.tenant_id and id=p.supplier_id)
 );
end $$;

create function finance.independent_payment_reviewer(p procurement.payment_proposals)
returns boolean language sql stable security definer set search_path='' as $$
 select auth.uid() not in (p.created_by,p.prepared_by,p.submitted_by)
 and not exists(select 1 from workflow.approval_requests a
  join workflow.approval_decisions d on d.tenant_id=a.tenant_id and d.approval_request_id=a.id
  where a.tenant_id=p.tenant_id and a.document_type='payment_proposal' and a.document_id=p.id
    and a.status='approved' and d.actor_id=auth.uid())
 and not exists(select 1 from finance.payment_checks where proposal_id=p.id and sent_by=auth.uid());
$$;

-- The same detail feeds the branch proposal register and the head-office queue.
-- A review-only user cannot read unrelated proposals, posted payments or AP.
create function finance.payment_policy_detail(proposal uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare p procurement.payment_proposals%rowtype; detail jsonb; reviewer boolean;
begin
 select * into p from procurement.payment_proposals where id=proposal;
 if not found then return null; end if;
 reviewer:=p.status='approved' and finance.payment_permission(p.tenant_id,p.legal_entity_id,p.branch_id,'finance.payments.review');
 if reviewer or finance.payable_read_allowed(p.tenant_id,p.legal_entity_id,p.branch_id) then
  detail:=finance.payment_assessment(p);
  if detail->>'stage'='head_office' then
   return detail||jsonb_build_object('can_review',reviewer and finance.independent_payment_reviewer(p));
  elsif finance.payable_read_allowed(p.tenant_id,p.legal_entity_id,p.branch_id) then
   return detail;
  end if;
 end if;
 return null;
end $$;
revoke all on function finance.payment_reviewer_active(uuid,uuid),finance.payment_permission(uuid,uuid,uuid,text),
 finance.payment_rate_version(uuid,text,date),finance.payment_assessment(procurement.payment_proposals),
 finance.independent_payment_reviewer(procurement.payment_proposals),finance.payment_policy_detail(uuid)
 from public,anon,authenticated;
grant execute on function finance.payment_policy_detail(uuid) to authenticated;
create policy payment_group_review on procurement.payment_proposals for select to authenticated using(
 status='approved' and coalesce((finance.payment_policy_detail(id)->>'can_review')::boolean,false)
);
create or replace view api.payment_proposals with(security_invoker=true) as
 select p.tenant_id,p.legal_entity_id,p.branch_id,p.id,p.status,
 sales.flow_exact_json(to_jsonb(p))||jsonb_build_object('payment_policy',finance.payment_policy_detail(p.id)) detail
 from procurement.payment_proposals p;

-- Every path locks proposals first and the group second. Submissions, reviews
-- and posts lock one proposal, then share the group lock until the transaction
-- ends. Configuration writes lock the open proposals, then hold the group lock
-- exclusively, because their history and checks reference those proposals.
create function finance.enforce_supplier_payment_policy()
returns trigger language plpgsql security definer set search_path='' as $$
declare a finance.payment_checks%rowtype; detail jsonb; configured boolean;
begin
 perform pg_advisory_xact_lock_shared(hashtextextended('payment.policy:'||new.tenant_id::text,0));
 select * into a from finance.payment_checks where proposal_id=new.id;
 if new.status in ('draft','cancelled','rejected') then
  if a.sent_reference is not null then
   raise exception using errcode='55000',message='PAYMENT_ALREADY_SENT'; end if;
  delete from finance.payment_checks where proposal_id=new.id;
 elsif old.status='draft' then
  select exists(select 1 from finance.payment_policies where tenant_id=new.tenant_id) into configured;
  if configured then
   insert into finance.payment_checks(tenant_id,proposal_id,rate_version)
    values(new.tenant_id,new.id,finance.payment_rate_version(new.tenant_id,new.currency_code,new.document_date));
   if finance.payment_assessment(new)->>'stage'='rate_required' then
    raise exception using errcode='55000',message='GROUP_PAYMENT_RATE_REQUIRED'; end if;
  end if;
 elsif new.status='posted' then
  -- Runs inside post_supplier_payment. Failure rolls back the entire posting,
  -- including the journal and allocations. A command replay never reaches here.
  detail:=finance.payment_assessment(old);
  if detail->>'stage'='rate_required' then
   raise exception using errcode='55000',message='GROUP_PAYMENT_RATE_REQUIRED';
  elsif detail->>'stage'<>'ready' then
   raise exception using errcode='55000',message='HEAD_OFFICE_APPROVAL_REQUIRED'; end if;
  if a.decision_by=auth.uid() then
   raise exception using errcode='42501',message='SEGREGATION_OF_DUTIES_VIOLATION'; end if;
  if a.sent_reference is not null and not exists(
   select 1 from procurement.supplier_payments where proposal_id=new.id and reference=a.sent_reference
  ) then raise exception using errcode='55000',message='SENT_PAYMENT_REFERENCE_MISMATCH'; end if;
  update finance.payment_checks set final_snapshot=detail where proposal_id=new.id;
 elsif finance.payment_assessment(new)->>'stage'='rate_required' then
  raise exception using errcode='55000',message='GROUP_PAYMENT_RATE_REQUIRED';
 end if;
 return new;
end $$;
revoke all on function finance.enforce_supplier_payment_policy() from public,anon,authenticated;
create trigger payment_policy_guard before update of status on procurement.payment_proposals
 for each row execute function finance.enforce_supplier_payment_policy();

-- Keep a per-proposal record for the applied change, independent of an earlier
-- preview. A preview never locks invoices or changes a decision.
create table finance.payment_limit_history (
 tenant_id uuid not null, policy_version bigint not null, proposal_id uuid not null,
 command_id uuid not null, changed_by uuid not null references auth.users(id),
 changed_at timestamptz not null default clock_timestamp(), effect jsonb not null,
 primary key (tenant_id,policy_version,proposal_id),
 foreign key (tenant_id,proposal_id) references procurement.payment_proposals(tenant_id,id)
);
alter table finance.payment_limit_history enable row level security;
alter table finance.payment_limit_history force row level security;
revoke all on finance.payment_limit_history from public,anon,authenticated;
create trigger immutable before update or delete on finance.payment_limit_history
 for each row execute function workflow.reject_history_mutation();

create function finance.payment_limit_impact(t uuid, company uuid, currency text, proposed numeric)
returns table(proposal_id uuid, company_id uuid, status text, previous_limit numeric,
 effective_limit numeric, group_amount numeric, sent boolean, needs_review boolean)
language sql stable security definer set search_path='' as $$
 with priced as (
   select p.id,p.legal_entity_id,p.status,least(g.maximum,l.maximum) old_limit,
     case when company is null then least(proposed,l.maximum) else least(proposed,g.maximum) end new_limit,
     p.total * (case when p.currency_code=currency then 1 else r.rate end) amount,
     a.sent_reference is not null already_sent,
     a.decision='approved' and finance.payment_reviewer_active(t,a.decision_by) decided
   from procurement.payment_proposals p
   left join finance.payment_policies g on g.tenant_id=p.tenant_id
   left join finance.payment_company_limits l on (l.tenant_id,l.legal_entity_id)=(p.tenant_id,p.legal_entity_id)
   left join finance.payment_checks a on a.proposal_id=p.id
   left join finance.payment_policy_rates r on r.tenant_id=p.tenant_id and r.version=
     case when p.status='draft' then finance.payment_rate_version(t,p.currency_code,p.document_date) else a.rate_version end
   where p.tenant_id=t and (company is null or p.legal_entity_id=company)
     and p.status in ('draft','pending_approval','approved')
 )
 select id,legal_entity_id,status,old_limit,new_limit,amount,already_sent,
   amount>new_limit and decided is not true from priced
$$;
revoke all on function finance.payment_limit_impact(uuid,uuid,text,numeric) from public,anon,authenticated;

create function api.preview_supplier_payment_limit(p_tenant_id uuid,p_legal_entity_id uuid,p_branch_id uuid,
 p_action text,p_currency text,p_maximum text,p_expected_version bigint)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare permission text; g finance.payment_policies%rowtype; proposed numeric;
begin
 permission:=case p_action when 'company' then 'finance.payments.limit' when 'group' then 'finance.payments.policy' end;
 if permission is null or p_legal_entity_id is null or p_branch_id is null or
   not finance.payment_permission(p_tenant_id,p_legal_entity_id,p_branch_id,permission) then
  raise exception using errcode='42501',message='PAYMENT_POLICY_ACCESS_REQUIRED'; end if;
 perform core.wave3_require_scope(p_tenant_id,permission,p_legal_entity_id,p_branch_id);
 select * into g from finance.payment_policies where tenant_id=p_tenant_id;
 if p_expected_version is distinct from coalesce(g.version,0) then
   raise exception using errcode='40001',message='PAYMENT_POLICY_CHANGED';end if;
 proposed:=sales.wave3_decimal_string(to_jsonb(p_maximum),'maximum',6,true,0,null);
 if proposed is null or proposed<0 or proposed>=100000000000000
   or (p_action='company' and (g.version is null or proposed>g.maximum))
   or (g.version is not null and p_currency is distinct from g.currency_code)
   or not exists(select 1 from core.currencies where code=p_currency and active) then
  raise exception using errcode='22023',message='INVALID_PAYMENT_LIMIT'; end if;
 return jsonb_build_object(
   'version',coalesce(g.version,0),
   'reviewers',(select count(*) from core.memberships m where m.tenant_id=p_tenant_id and m.status='active'
     and finance.payment_reviewer_active(p_tenant_id,m.user_id)),
   'companies',(select coalesce(jsonb_agg(to_jsonb(q) order by q.name,q.company_id),'[]') from (
     select i.company_id,e.name,count(*) outstanding,count(*) filter(where i.group_amount is null) missing_rate,
       count(*) filter(where i.needs_review) needs_review,count(*) filter(where i.sent) sent,
       count(*) filter(where i.sent and (i.needs_review or i.group_amount is null)) reconcile
     from finance.payment_limit_impact(p_tenant_id,case when p_action='company' then p_legal_entity_id end,
         p_currency,proposed) i join core.legal_entities e on e.tenant_id=p_tenant_id and e.id=i.company_id
     group by i.company_id,e.name) q));
end $$;
revoke all on function api.preview_supplier_payment_limit(uuid,uuid,uuid,text,text,text,bigint) from public,anon,service_role;
grant execute on function api.preview_supplier_payment_limit(uuid,uuid,uuid,text,text,text,bigint) to authenticated;

create function api.supplier_payment_policy(p_tenant_id uuid,p_legal_entity_id uuid,p_branch_id uuid)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare
 group_access boolean:=finance.payment_permission(p_tenant_id,p_legal_entity_id,p_branch_id,'finance.payments.policy');
 company_access boolean:=finance.payment_permission(p_tenant_id,p_legal_entity_id,p_branch_id,'finance.payments.limit');
 g finance.payment_policies%rowtype; local_limit numeric;
begin
 if p_branch_id is null or p_legal_entity_id is null or not (group_access or company_access) then
  raise exception using errcode='42501',message='PAYMENT_POLICY_ACCESS_REQUIRED'; end if;
 perform core.wave3_require_scope(p_tenant_id,case when group_access then 'finance.payments.policy'
  else 'finance.payments.limit' end,p_legal_entity_id,p_branch_id);
 select * into g from finance.payment_policies where tenant_id=p_tenant_id;
 select maximum into local_limit from finance.payment_company_limits
 where tenant_id=p_tenant_id and legal_entity_id=p_legal_entity_id;
 return jsonb_build_object(
  'id',p_legal_entity_id,'version',coalesce(g.version,0),'currency',g.currency_code,
  'maximum',trim_scale(g.maximum)::text,'company_limit',trim_scale(local_limit)::text,
  'limit',trim_scale(least(g.maximum,local_limit))::text,'can_group',group_access,
  'can_company',company_access,'company',(select name from core.legal_entities where id=p_legal_entity_id),
  'business_date',core.legal_entity_business_date(p_tenant_id,p_legal_entity_id),
  'currencies',(select jsonb_agg(code order by display_order,code) from core.currencies where active),
  'rates',case when group_access then (select jsonb_agg(jsonb_build_object(
    'currency',r.currency_code,'date',r.effective_date,'rate',trim_scale(r.rate)::text,'version',r.version))
   from (select * from finance.payment_policy_rates where tenant_id=p_tenant_id order by version desc limit 20) r) end);
end $$;

create function api.payment_policy_command(
 p_tenant_id uuid,p_legal_entity_id uuid,p_branch_id uuid,p_command_id uuid,p_idempotency_key uuid,
 p_client_timestamp timestamptz,p_payload jsonb,p_expected_entity_version bigint default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 action text:=p_payload->>'policy_action'; permission text;
 v_command text:='finance.payment_policy.'||action;
 v_hash text; v_result jsonb; v_before jsonb; detail jsonb;
 v_id uuid; v_actor uuid:=auth.uid();
 reason text:=nullif(btrim(p_payload->>'reason'),'');
 ref text:=nullif(btrim(p_payload->>'reference'),'');
 v_currency text:=p_payload->>'currency'; amount numeric; rate_date date;
 g finance.payment_policies%rowtype; p procurement.payment_proposals%rowtype;
begin
 permission:=case action when 'group' then 'finance.payments.policy' when 'rate' then 'finance.payments.policy'
  when 'company' then 'finance.payments.limit' when 'sent' then 'finance.payments.post'
  when 'approve' then 'finance.payments.review' when 'reject' then 'finance.payments.review' end;
 if permission is null or p_client_timestamp is null or p_legal_entity_id is null or p_branch_id is null then
  raise exception using errcode='22023',message='INVALID_COMMAND'; end if;
 perform core.wave3_require_scope(p_tenant_id,permission,p_legal_entity_id,p_branch_id);
 if not core.session_has_mfa() or
    (action<>'sent' and not finance.payment_permission(p_tenant_id,p_legal_entity_id,p_branch_id,permission)) then
  raise exception using errcode='42501',message='PAYMENT_POLICY_ACCESS_REQUIRED'; end if;
 v_hash:=core.wave3_request_hash(v_command,p_command_id,p_tenant_id,p_legal_entity_id,p_branch_id,p_payload,p_expected_entity_version);
 v_result:=core.wave3_replay(p_tenant_id,v_command,p_command_id,p_idempotency_key,v_hash);
 if v_result is not null then return v_result; end if;
 if length(reason)>1000 or (action in ('group','company','rate','reject') and reason is null) then
  raise exception using errcode='22023',message='REASON_REQUIRED'; end if;

 if action in ('group','rate','company') then
  v_id:=p_legal_entity_id;
  if (p_payload->>'id')::uuid is distinct from v_id then
   raise exception using errcode='22023',message='LEGAL_ENTITY_SCOPE_INVALID'; end if;
  -- Wait here for a payment already in progress. Taking the group lock first
  -- would deadlock with it.
  perform 1 from procurement.payment_proposals where tenant_id=p_tenant_id
   and status in ('draft','pending_approval','approved') order by id for key share;
  perform pg_advisory_xact_lock(hashtextextended('payment.policy:'||p_tenant_id::text,0));
  select * into g from finance.payment_policies where tenant_id=p_tenant_id;
  v_before:=api.supplier_payment_policy(p_tenant_id,p_legal_entity_id,p_branch_id);
  perform core.wave3_assert_expected_version(coalesce(g.version,0),p_expected_entity_version,v_before);
  if action<>'group' and g.version is null then
   raise exception using errcode='55000',message='GROUP_LIMIT_REQUIRED'; end if;
  if action in ('group','rate') and not exists(select 1 from core.currencies where core.currencies.code=v_currency and active) then
   raise exception using errcode='22023',message='INVALID_GROUP_CURRENCY'; end if;
  if action='rate' then
   amount:=sales.wave3_decimal_string(p_payload->'rate','rate',10,true,0,null);
   rate_date:=(p_payload->>'date')::date;
   if amount<=0 or amount>=10000000000 or v_currency=g.currency_code or rate_date is null
      or rate_date>core.legal_entity_business_date(p_tenant_id,p_legal_entity_id) then
    raise exception using errcode='22023',message='INVALID_GROUP_RATE'; end if;
   insert into finance.payment_policy_rates(tenant_id,currency_code,effective_date,rate,version,approved_by)
    values(p_tenant_id,v_currency,rate_date,amount,g.version+1,v_actor);
  else
   amount:=sales.wave3_decimal_string(p_payload->'maximum','maximum',6,true,0,null);
   if amount<0 or amount>=100000000000000 then
    raise exception using errcode='22023',message='INVALID_PAYMENT_LIMIT'; end if;
   insert into finance.payment_limit_history(tenant_id,policy_version,proposal_id,command_id,changed_by,effect)
    select p_tenant_id,coalesce(g.version,0)+1,i.proposal_id,p_command_id,v_actor,to_jsonb(i)
    from finance.payment_limit_impact(p_tenant_id,case when action='company' then p_legal_entity_id end,
      case when action='company' then g.currency_code else v_currency end,amount) i;
   if action='company' then
    if amount>g.maximum then raise exception using errcode='22023',message='COMPANY_LIMIT_EXCEEDS_GROUP'; end if;
    insert into finance.payment_company_limits(tenant_id,legal_entity_id,maximum)
     values(p_tenant_id,p_legal_entity_id,amount)
     on conflict(tenant_id,legal_entity_id) do update set maximum=excluded.maximum;
   else
    if g.version is not null and g.currency_code<>v_currency then
     raise exception using errcode='22023',message='GROUP_CURRENCY_LOCKED'; end if;
    insert into finance.payment_policies(tenant_id,currency_code,maximum,version)
     values(p_tenant_id,v_currency,amount,1)
     on conflict(tenant_id) do update set maximum=excluded.maximum,version=g.version+1;
   end if;
  end if;
  if action<>'group' then
   update finance.payment_policies set version=version+1 where tenant_id=p_tenant_id;
  end if;
  -- Freeze a first rate for in-flight proposals on activation or resolution of
  -- a missing rate. Never change an existing comparison or a posted record.
  if g.version is null or action='rate' then
   insert into finance.payment_checks as c(tenant_id,proposal_id,rate_version)
   select t.tenant_id,t.id,finance.payment_rate_version(t.tenant_id,t.currency_code,t.document_date)
   from procurement.payment_proposals t where t.tenant_id=p_tenant_id and t.status in ('approved','pending_approval')
    and (action='group' or t.currency_code=v_currency)
   on conflict(proposal_id) do update set rate_version=excluded.rate_version,revision=c.revision+1
   where c.rate_version is null and excluded.rate_version is not null;
  end if;
  v_result:=api.supplier_payment_policy(p_tenant_id,p_legal_entity_id,p_branch_id);
 else
  v_id:=(p_payload->>'document_id')::uuid;
  select * into p from procurement.payment_proposals where tenant_id=p_tenant_id and id=v_id
   and legal_entity_id=p_legal_entity_id and branch_id=p_branch_id for update;
  if not found or p.status<>'approved' then
   raise exception using errcode='55000',message='PAYMENT_APPROVAL_REQUIRED'; end if;
  perform pg_advisory_xact_lock_shared(hashtextextended('payment.policy:'||p_tenant_id::text,0));
  detail:=finance.payment_assessment(p);
  if action<>'sent' then
   if detail->>'stage' is distinct from 'head_office' then
    raise exception using errcode='55000',message='HEAD_OFFICE_NOT_PENDING'; end if;
   if finance.independent_payment_reviewer(p) is not true then
    raise exception using errcode='42501',message='SEGREGATION_OF_DUTIES_VIOLATION'; end if;
  end if;
  v_before:=jsonb_build_object('id',v_id,'payment_policy',detail,'version',p.version);
  perform core.wave3_assert_expected_version(p.version,p_expected_entity_version,v_before);
  perform core.wave3_assert_expected_version(coalesce((detail->>'version')::bigint,0),(p_payload->>'policy_version')::bigint,v_before);
  perform core.wave3_assert_expected_version(coalesce((detail->>'revision')::bigint,0),(p_payload->>'review_revision')::bigint,v_before);
  if action='sent' then
   if ref is null or length(ref)>140 or detail->>'sent_reference' is not null then
    raise exception using errcode='22023',message='PAYMENT_REFERENCE_REQUIRED'; end if;
   if exists(select 1 from finance.payment_checks where proposal_id=v_id and decision_by=v_actor) then
    raise exception using errcode='42501',message='SEGREGATION_OF_DUTIES_VIOLATION'; end if;
   insert into finance.payment_checks as c(tenant_id,proposal_id,sent_reference,sent_by,sent_at)
    values(p_tenant_id,v_id,ref,v_actor,clock_timestamp()) on conflict(proposal_id) do update
    set sent_reference=ref,sent_by=v_actor,sent_at=clock_timestamp(),revision=c.revision+1;
  else
   if detail->>'sent_reference' is not null and reason is null then
    raise exception using errcode='22023',message='RECONCILIATION_REASON_REQUIRED'; end if;
   update finance.payment_checks set decision=case when action='approve' then 'approved' else 'rejected' end,
    decision_by=v_actor,decided_at=clock_timestamp(),note=reason,decision_version=(detail->>'version')::bigint,
    revision=revision+1 where proposal_id=v_id;
   if not found then raise exception using errcode='55000',message='HEAD_OFFICE_NOT_PENDING'; end if;
  end if;
  v_result:=jsonb_build_object('id',v_id,'payment_policy',finance.payment_assessment(p),'version',p.version);
 end if;
 return core.wave3_finish_command(p_tenant_id,v_command,p_command_id,
  case when action in ('group','company','rate') then 'payment_policy' else 'payment_proposal' end,
  v_id,p_idempotency_key,v_hash,v_before,v_result,p_legal_entity_id,p_branch_id,
  jsonb_build_object('reason',reason,'policy_action',action));
end $$;
revoke all on function api.supplier_payment_policy(uuid,uuid,uuid),
 api.payment_policy_command(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint) from public,anon,authenticated;
grant execute on function api.supplier_payment_policy(uuid,uuid,uuid),
 api.payment_policy_command(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint) to authenticated;
