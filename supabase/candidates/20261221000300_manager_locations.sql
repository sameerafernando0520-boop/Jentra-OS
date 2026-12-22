-- Existing appointments retain their original grant. Each additional location
-- owns a separate scoped role assignment in the same authorization model.
-- No tenant-wide grants are generated from branch or company assignments.
create table core.organization_manager_locations (
  tenant_id uuid not null references core.tenants (id),
  appointment_id uuid not null,
  assignment_id uuid not null,
  legal_entity_id uuid not null,
  branch_id uuid,
  primary key (tenant_id, assignment_id),
  unique nulls not distinct (tenant_id, appointment_id, legal_entity_id, branch_id),
  foreign key (tenant_id, appointment_id) references core.organization_manager_appointments (tenant_id, id),
  foreign key (tenant_id, legal_entity_id) references core.legal_entities (tenant_id, id),
  foreign key (tenant_id, legal_entity_id, branch_id) references core.branches (tenant_id, legal_entity_id, id),
  constraint organization_manager_locations_assignment_fkey
    foreign key (tenant_id, assignment_id) references core.role_assignments (tenant_id, id)
    deferrable initially deferred
);
create index organization_manager_locations_scope
  on core.organization_manager_locations (tenant_id, legal_entity_id, branch_id);
alter table core.organization_manager_locations enable row level security;
alter table core.organization_manager_locations force row level security;
revoke all on core.organization_manager_locations from public, anon, authenticated;

create or replace function core.organization_appointment_json(p core.organization_manager_appointments)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'membership_id', p.membership_id, 'department', p.department_code,
    'role_id', p.role_id, 'legal_entity_id', p.legal_entity_id, 'branch_id', p.branch_id,
    'status', p.status, 'version', p.version,
    'locations', coalesce((select jsonb_agg(jsonb_build_object(
      'legal_entity_id', l.legal_entity_id, 'branch_id', l.branch_id,
      'company_name', e.name, 'branch_name', b.name
    ) order by l.first_location desc, e.name, b.name, l.legal_entity_id, l.branch_id)
    from (
      select true as first_location, p.legal_entity_id, p.branch_id where p.status = 'active'
      union all
      select false, x.legal_entity_id, x.branch_id from core.organization_manager_locations as x
        where (x.tenant_id, x.appointment_id) = (p.tenant_id, p.id)
    ) as l
    left join core.legal_entities as e on (e.tenant_id, e.id) = (p.tenant_id, l.legal_entity_id)
    left join core.branches as b on (b.tenant_id, b.id) = (p.tenant_id, l.branch_id)), '[]'::jsonb));
$$;

-- Older clients know only the first location. Do not let a single-location
-- update/revoke silently leave additional grants behind or delete them.
create function core.organization_require_location_set()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists (select 1 from core.organization_manager_locations
      where (tenant_id, appointment_id) = (old.tenant_id, old.id)) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_MULTIPLE_LOCATIONS';
  end if;
  return new;
end;
$$;
create trigger organization_require_location_set before update on core.organization_manager_appointments
  for each row execute function core.organization_require_location_set();

create or replace function core.organization_guard_appointed_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_owner record;
begin
  select ap.membership_id, ap.role_id, ap.legal_entity_id, ap.branch_id into v_owner
    from core.organization_manager_appointments as ap
    where ap.tenant_id = new.tenant_id and ap.assignment_id = new.id and ap.status = 'active'
  union all
  select ap.membership_id, ap.role_id, x.legal_entity_id, x.branch_id
    from core.organization_manager_locations as x
    join core.organization_manager_appointments as ap on (ap.tenant_id, ap.id) = (x.tenant_id, x.appointment_id)
    where x.tenant_id = new.tenant_id and x.assignment_id = new.id and ap.status = 'active';
  if found then
    if (v_owner.membership_id, v_owner.role_id, v_owner.legal_entity_id, v_owner.branch_id)
        is distinct from (new.membership_id, new.role_id, new.legal_entity_id, new.branch_id) then
      raise exception using errcode = '42501', message = 'APPOINTMENT_SCOPE_PROTECTED';
    end if;
    return new;
  end if;
  if exists (
    select 1 from core.organization_manager_appointments as ap
    join core.role_permissions as rp on (rp.tenant_id, rp.role_id) = (new.tenant_id, new.role_id)
    join core.permissions as p on p.code = rp.permission_code
    where ap.tenant_id = new.tenant_id and ap.membership_id = new.membership_id and ap.status = 'active'
      and p.module = core.organization_department_module(ap.department_code)
  ) then
    raise exception using errcode = '42501', message = 'APPOINTMENT_SCOPE_PROTECTED';
  end if;
  return new;
end;
$$;

create or replace function core.organization_guard_appointed_role()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_module text;
begin
  select module into v_module from core.permissions where code = new.permission_code;
  if exists (
    select 1 from core.organization_manager_appointments
    where tenant_id = new.tenant_id and role_id = new.role_id and status = 'active'
      and core.organization_department_module(department_code) is distinct from v_module
  ) or exists (
    select 1 from core.role_assignments as a
    join core.organization_manager_appointments as ap
      on (ap.tenant_id, ap.membership_id) = (a.tenant_id, a.membership_id) and ap.status = 'active'
    where a.tenant_id = new.tenant_id and a.role_id = new.role_id
      and ap.assignment_id is distinct from a.id
      and not exists (select 1 from core.organization_manager_locations as x
        where (x.tenant_id, x.appointment_id, x.assignment_id) = (a.tenant_id, ap.id, a.id))
      and core.organization_department_module(ap.department_code) = v_module
  ) then
    raise exception using errcode = '42501', message = 'APPOINTMENT_ROLE_PROTECTED';
  end if;
  return new;
end;
$$;

-- Save one complete, explicit set under the same tenant lock as the original
-- appointment APIs. Empty or incomplete input must never mean "all companies".
create function api.organization_save_manager_locations(
  p_tenant_id uuid, p_membership_id uuid, p_department text, p_locations jsonb,
  p_role_id uuid default null, p_appointment_id uuid default null,
  p_expected_version bigint default null, p_revoke boolean default false
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid;
  v_appointment core.organization_manager_appointments;
  v_before jsonb;
  v_after jsonb;
  v_event text;
  v_previous uuid[] := '{}';
  v_role uuid;
  v_locations jsonb;
  v_first record;
  v_location record;
begin
  perform 1 from core.tenants where id = p_tenant_id for update;
  v_actor := core.organization_require_appointer(p_tenant_id);
  if core.organization_department_module(p_department) is null then
    raise exception using errcode = '22023', message = 'APPOINTMENT_DEPARTMENT_INVALID';
  end if;
  if p_appointment_id is not null then
    v_appointment := core.organization_locked_appointment(p_tenant_id, p_appointment_id, p_expected_version);
    if (v_appointment.membership_id, v_appointment.department_code) is distinct from (p_membership_id, p_department) then
      raise exception using errcode = '22023', message = 'APPOINTMENT_MEMBER_INVALID';
    end if;
    v_before := core.organization_appointment_json(v_appointment);
    v_previous := array[v_appointment.assignment_id] || array(
      select assignment_id from core.organization_manager_locations
        where (tenant_id, appointment_id) = (p_tenant_id, p_appointment_id));
  elsif p_expected_version is not null or p_revoke then
    raise exception using errcode = '22023', message = 'APPOINTMENT_NOT_FOUND';
  elsif exists (select 1 from core.organization_manager_appointments
      where tenant_id = p_tenant_id and membership_id = p_membership_id
        and department_code = p_department and status = 'active') then
    raise exception using errcode = '23505', message = 'APPOINTMENT_EXISTS';
  end if;

  if p_revoke then
    if p_locations is distinct from '[]'::jsonb then
      raise exception using errcode = '22023', message = 'APPOINTMENT_SCOPE_INVALID';
    end if;
    v_locations := '[]';
  else
    if jsonb_typeof(p_locations) is distinct from 'array' or jsonb_array_length(p_locations) = 0
        or exists (select 1 from jsonb_array_elements(p_locations) as x
          where jsonb_typeof(x) <> 'object' or not (x ?& array['legal_entity_id','branch_id'])
            or x - 'legal_entity_id' - 'branch_id' <> '{}'::jsonb) then
      raise exception using errcode = '22023', message = 'APPOINTMENT_SCOPE_INVALID';
    end if;
    v_role := coalesce(p_role_id, core.organization_department_role(p_tenant_id, p_department));
    if exists (
      select 1 from jsonb_to_recordset(p_locations) as l(legal_entity_id uuid, branch_id uuid)
      group by l.legal_entity_id
      having (l.legal_entity_id is null and jsonb_array_length(p_locations) > 1)
        or (count(*) > 1 and count(*) > count(distinct l.branch_id))
    ) then
      raise exception using errcode = '22023', message = 'APPOINTMENT_SCOPE_OVERLAP';
    end if;
    for v_location in select * from jsonb_to_recordset(p_locations) as l(legal_entity_id uuid, branch_id uuid)
    loop
      perform core.organization_check_appointment(p_tenant_id, p_membership_id, p_department, v_role,
        v_location.legal_entity_id, v_location.branch_id);
    end loop;
    -- Reuse unchanged assignments, including when removing the first grant.
    select jsonb_agg(jsonb_build_object('legal_entity_id', l.entity, 'branch_id', l.branch,
        'assignment_id', coalesce(a.id, gen_random_uuid())) order by l.i)
    into v_locations
    from (select i, (x->>'legal_entity_id')::uuid as entity, (x->>'branch_id')::uuid as branch
      from jsonb_array_elements(p_locations) with ordinality as loc(x, i)) as l
    left join core.role_assignments as a on a.tenant_id = p_tenant_id and a.id = any(v_previous)
      and a.role_id = v_role and (a.legal_entity_id, a.branch_id) is not distinct from (l.entity, l.branch);
    if cardinality(v_previous) = jsonb_array_length(v_locations)
        and not exists (select 1 from jsonb_array_elements(v_locations) as x
          where (x->>'assignment_id')::uuid <> all(v_previous)) then
      raise exception using errcode = '22023', message = 'APPOINTMENT_UNCHANGED';
    end if;
    select * into v_first from jsonb_to_record(v_locations->0) as l(
      legal_entity_id uuid, branch_id uuid, assignment_id uuid);
  end if;

  delete from core.organization_manager_locations
    where (tenant_id, appointment_id) = (p_tenant_id, p_appointment_id);
  if p_revoke then
    v_event := 'organization.manager_appointment_revoked';
    update core.organization_manager_appointments set status = 'revoked', assignment_id = null,
      version = version + 1, updated_by = v_actor, updated_at = clock_timestamp()
    where tenant_id = p_tenant_id and id = p_appointment_id returning * into v_appointment;
  elsif p_appointment_id is null then
    v_event := 'organization.manager_appointed';
    v_before := jsonb_build_object('removed_assignments',
      core.organization_clear_department_access(p_tenant_id, p_membership_id, p_department));
    insert into core.organization_manager_appointments (tenant_id, membership_id, department_code,
      role_id, legal_entity_id, branch_id, assignment_id, created_by, updated_by)
    values (p_tenant_id, p_membership_id, p_department, v_role, v_first.legal_entity_id,
      v_first.branch_id, v_first.assignment_id, v_actor, v_actor) returning * into v_appointment;
  else
    v_event := 'organization.manager_appointment_changed';
    update core.organization_manager_appointments set role_id = v_role,
      legal_entity_id = v_first.legal_entity_id, branch_id = v_first.branch_id,
      assignment_id = v_first.assignment_id, version = version + 1, updated_by = v_actor,
      updated_at = clock_timestamp()
    where tenant_id = p_tenant_id and id = p_appointment_id returning * into v_appointment;
  end if;
  delete from core.role_assignments as a where a.tenant_id = p_tenant_id and a.id = any(v_previous)
    and not exists (select 1 from jsonb_array_elements(v_locations) as x where (x->>'assignment_id')::uuid = a.id);
  insert into core.organization_manager_locations (tenant_id, appointment_id, assignment_id, legal_entity_id, branch_id)
    select p_tenant_id, v_appointment.id, l.assignment_id, l.legal_entity_id, l.branch_id
    from jsonb_to_recordset(v_locations) as l(assignment_id uuid, legal_entity_id uuid, branch_id uuid)
    where l.assignment_id <> v_appointment.assignment_id;
  insert into core.role_assignments (id, tenant_id, membership_id, role_id, legal_entity_id, branch_id, created_by)
    select l.assignment_id, p_tenant_id, p_membership_id, v_role, l.legal_entity_id, l.branch_id, v_actor
    from jsonb_to_recordset(v_locations) as l(assignment_id uuid, legal_entity_id uuid, branch_id uuid)
    where l.assignment_id <> all(v_previous);

  v_after := core.organization_appointment_json(v_appointment);
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, before_context, after_context, occurred_at)
  values (p_tenant_id, v_actor, gen_random_uuid(), v_event, 'manager_appointment', v_appointment.id,
    v_appointment.legal_entity_id, v_appointment.branch_id, v_before, v_after, clock_timestamp());
  return v_after;
end;
$$;

-- Page by a deterministic key, retaining one deadline cutoff so an item does
-- not move between the overdue and upcoming groups during a page traversal.
-- p_item_id + p_source is also the permission recheck before opening a source.
create function api.organization_action_queue_page(
  p_tenant_id uuid, p_include_closed boolean default false, p_page_size integer default 25,
  p_after jsonb default null, p_legal_entity_id uuid default null, p_branch_id uuid default null,
  p_item_id uuid default null, p_source text default null,
  p_current_branch boolean default false, p_kind text default null, p_department text default null
) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_admin boolean;
  v_items jsonb;
  v_next jsonb;
  v_last jsonb;
  v_as_of timestamptz := statement_timestamp();
  v_apps text[] := '{}';
  v_app text;
begin
  if not core.is_tenant_member(p_tenant_id) then
    raise exception using errcode = '42501', message = 'WORK_ITEM_ACCESS_DENIED';
  end if;
  if p_page_size is null or p_page_size not between 1 and 500 or (p_item_id is null) <> (p_source is null)
      or p_current_branch is null or (p_current_branch and (p_legal_entity_id is null or p_branch_id is null))
      or (p_kind is not null and p_kind not in ('approval','profile_review','task'))
      or (p_department is not null and core.organization_department_module(p_department) is null)
      or (p_after is not null and (jsonb_typeof(p_after) <> 'object'
        or not (p_after ?& array['as_of','overdue','due_at','created_at','id','source'])
        or (p_after->>'as_of')::timestamptz is null or (p_after->>'overdue')::boolean is null
        or (p_after->>'created_at')::timestamptz is null or (p_after->>'id')::uuid is null
        or p_after->>'source' is null)) then
    raise exception using errcode = '22023', message = 'WORK_QUEUE_PAGE_INVALID';
  end if;
  v_as_of := least(v_as_of, (p_after->>'as_of')::timestamptz);
  v_admin := core.organization_can_manage_staff(p_tenant_id, v_actor);

  -- Mobile reviews need a live MFA session. Exclude inaccessible apps without
  -- suppressing ordinary tasks, and expose no phone or employee information.
  if p_legal_entity_id is not null and p_branch_id is not null
      and core.organization_scope_valid(p_tenant_id, p_legal_entity_id, p_branch_id) then
    foreach v_app in array array['employee', 'sales'] loop
      begin
        perform mobile_enrollment.require_staff(p_tenant_id, v_app, 'review', p_legal_entity_id, p_branch_id);
        v_apps := array_append(v_apps, v_app);
      exception when insufficient_privilege then
        null;
      end;
    end loop;
  end if;

  -- Authorize each distinct department and location once per request. These
  -- results are never carried over to the next page or shared with other users.
  with work_scopes as materialized (
    select distinct w.department_code, w.legal_entity_id, w.branch_id
    from core.organization_work_items w
    where w.tenant_id = p_tenant_id and (p_include_closed or w.status in ('open', 'in_progress'))
      and (p_item_id is null or (p_source = 'work_item' and w.id = p_item_id))
      and (not p_current_branch or (w.legal_entity_id,w.branch_id)=(p_legal_entity_id,p_branch_id))
      and (p_kind is null or w.kind = p_kind)
      and (p_department is null or w.department_code = p_department)
  ), allowed_work as materialized (
    select s.* from work_scopes s
    where core.organization_scope_valid(p_tenant_id, s.legal_entity_id, s.branch_id)
      and (v_admin or core.has_permission(p_tenant_id,
        core.organization_department_module(s.department_code) || '.queue.work', s.legal_entity_id, s.branch_id))
  ), entries as (
    select 'work_item' as source, w.id, w.kind, w.department_code as department, w.title,
      w.legal_entity_id, w.branch_id, w.assignee_membership_id, coalesce(am.user_id = v_actor, false) as assigned_to_me,
      w.due_at, w.status, w.version, w.source_type, w.source_id, w.created_at,
      case when w.kind = 'task' then 'queue' else 'source' end as decide_in
    from core.organization_work_items as w
    join allowed_work as s on s.department_code = w.department_code
      and s.legal_entity_id is not distinct from w.legal_entity_id
      and s.branch_id is not distinct from w.branch_id
    left join core.memberships as am on (am.tenant_id, am.id) = (w.tenant_id, w.assignee_membership_id)
    where w.tenant_id = p_tenant_id and (p_include_closed or w.status in ('open', 'in_progress'))
    union all
    select 'leave_request', r.id, 'approval', 'hr', 'Leave request', r.legal_entity_id, r.branch_id,
      null, false, r.start_utc, r.status, r.version, 'people.leave_request', r.id, r.created_at, 'source'
    from people.leave_requests as r
    where r.tenant_id = p_tenant_id and r.status = 'submitted'
      and core.has_permission(p_tenant_id, 'people.leave.approve', r.legal_entity_id, r.branch_id)
    union all
    select 'workflow_approval', a.id, 'approval', core.organization_approval_department(a.document_type),
      initcap(replace(a.document_type, '_', ' ')) || ' approval', a.legal_entity_id, a.branch_id,
      null, coalesce(a.assigned_to = v_actor, false), null, a.status, a.version, a.document_type, a.document_id,
      a.submitted_at, 'source'
    from workflow.approval_requests as a
    where a.tenant_id = p_tenant_id and a.status = 'submitted'
      and (core.has_permission(p_tenant_id, 'workflow.approvals.decide', a.legal_entity_id, a.branch_id)
        or (a.assigned_to = v_actor and exists (
          select 1 from core.memberships as m
          join core.role_assignments as g on (g.tenant_id, g.membership_id) = (m.tenant_id, m.id)
          where m.tenant_id = p_tenant_id and m.user_id = v_actor and m.status = 'active'
            and (g.legal_entity_id is null or g.legal_entity_id = a.legal_entity_id)
            and (g.branch_id is null or g.branch_id = a.branch_id))))
    union all
    select 'mobile_enrollment', r.id, 'profile_review', case when r.app = 'employee' then 'hr' else 'sales' end,
      initcap(r.app) || ' app enrollment', r.legal_entity_id, r.branch_id, null, false, null, r.status,
      r.version, r.app, r.id, r.submitted_at, 'source'
    from mobile_enrollment.requests as r
    where r.tenant_id = p_tenant_id and r.status = 'pending' and r.app = any(v_apps)
      and r.legal_entity_id = p_legal_entity_id and r.branch_id = p_branch_id
    union all
    -- The policy projects can_review only for independent, MFA-verified
    -- group reviewers when this proposal actually needs their decision.
    select 'head_office', p.id, 'approval', 'finance',
      'Supplier payment' || coalesce(' ' || p.document_number, '') || ' · Head office',
      p.legal_entity_id, p.branch_id, null, false, null, p.status, p.version,
      'payment_proposal', p.id, p.created_at, 'source'
    from procurement.payment_proposals as p
    where p.tenant_id = p_tenant_id and p.status = 'approved'
      and (finance.payment_policy_detail(p.id)->>'can_review')::boolean
  ), visible as (
    select e.*, coalesce(e.due_at < v_as_of and e.status in ('open', 'in_progress', 'submitted'), false) as overdue
    from entries as e
    where (p_item_id is null or (e.id, e.source) = (p_item_id, p_source))
      and (not p_current_branch or (e.legal_entity_id,e.branch_id)=(p_legal_entity_id,p_branch_id))
      and (p_kind is null or e.kind=p_kind)
      and (p_department is null or e.department=p_department)
      and (e.source = 'work_item' or core.organization_scope_valid(p_tenant_id, e.legal_entity_id, e.branch_id))
  ), page as (
    select x.* from visible as x
    where p_after is null or
      (not x.overdue, coalesce(x.due_at, 'infinity'::timestamptz), x.created_at, x.id, x.source)
        > (not (p_after->>'overdue')::boolean, coalesce((p_after->>'due_at')::timestamptz, 'infinity'::timestamptz),
          (p_after->>'created_at')::timestamptz, (p_after->>'id')::uuid, p_after->>'source')
    order by x.overdue desc, x.due_at nulls last, x.created_at, x.id, x.source
    limit p_page_size + 1
  )
  select coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object(
      'company_name', e.name, 'branch_name', b.name,
      'assignee_name', case when x.assignee_membership_id is not null
        then core.organization_member_name(p_tenant_id, x.assignee_membership_id) end
    ) order by x.overdue desc, x.due_at nulls last, x.created_at, x.id, x.source), '[]'::jsonb)
  into v_items
  from page as x
  left join core.legal_entities as e on (e.tenant_id, e.id) = (p_tenant_id, x.legal_entity_id)
  left join core.branches as b on (b.tenant_id, b.id) = (p_tenant_id, x.branch_id);

  if jsonb_array_length(v_items) > p_page_size then
    v_items := v_items - p_page_size;
    v_last := v_items->-1;
    v_next := jsonb_build_object('as_of', v_as_of, 'overdue', v_last->'overdue',
      'due_at', v_last->'due_at', 'created_at', v_last->'created_at', 'id', v_last->'id', 'source', v_last->'source');
  end if;
  return jsonb_build_object('tenant_id', p_tenant_id, 'generated_at', v_as_of, 'items', v_items, 'next_cursor', v_next);
end;
$$;

create or replace function api.organization_action_queue(p_tenant_id uuid, p_include_closed boolean default false)
returns jsonb language sql stable security definer set search_path = '' as $$
  select api.organization_action_queue_page(p_tenant_id, p_include_closed, 500);
$$;

revoke all on function core.organization_require_location_set(),
  api.organization_save_manager_locations(uuid, uuid, text, jsonb, uuid, uuid, bigint, boolean),
  api.organization_action_queue_page(uuid, boolean, integer, jsonb, uuid, uuid, uuid, text, boolean, text, text)
  from public, anon, authenticated;
grant execute on function api.organization_save_manager_locations(uuid, uuid, text, jsonb, uuid, uuid, bigint, boolean),
  api.organization_action_queue_page(uuid, boolean, integer, jsonb, uuid, uuid, uuid, text, boolean, text, text)
  to authenticated;
select organization_lifecycle.install_write_guards();
notify pgrst, 'reload schema';
