-- Phase 2 of docs/development/next-release-plan.md: branch-scoped manager
-- appointments and the organization action queue. Uninstalled candidate.
--
-- core.has_permission already honours the company and branch of a role
-- assignment. An appointment places a department role at a company and an
-- optional branch through one scoped core.role_assignments row, so
-- branch-aware commands open only there and tenant-wide checks refuse it.
-- The queue decides only its own tasks; approvals and profile reviews close
-- through their source commands and keep their independent checks.

create function core.organization_department_module(p_department text)
returns text language sql immutable set search_path = '' as $$
  select case p_department when 'hr' then 'people' when 'sales' then 'sales'
    when 'procurement' then 'procurement' when 'finance' then 'finance' when 'inventory' then 'inventory'
    when 'projects' then 'projects' when 'service' then 'service' end;
$$;

-- One queue permission per department module. Department roles hold every
-- permission of their module and owners every permission, so existing ones
-- receive the new permissions here; new ones receive them when created.
insert into core.permissions (code, module, description, privileged)
select d.module || '.queue.work', d.module, 'Work the ' || d.label || ' action queue', false
from (values ('people', 'HR'), ('sales', 'Sales'), ('procurement', 'Procurement'), ('finance', 'Finance'),
  ('inventory', 'Inventory'), ('projects', 'Projects'), ('service', 'Service')) as d(module, label)
on conflict (code) do nothing;

insert into core.role_permissions (tenant_id, role_id, permission_code)
select r.tenant_id, r.id, p.code from core.roles as r
join core.permissions as p on p.code in ('people.queue.work', 'sales.queue.work', 'procurement.queue.work',
  'finance.queue.work', 'inventory.queue.work', 'projects.queue.work', 'service.queue.work')
where r.is_system and (r.code in ('tenant_owner', 'tenant_admin')
  or (r.code like 'department.%' and p.module = core.organization_department_module(substr(r.code, 12))))
on conflict (role_id, permission_code) do nothing;

create table core.organization_manager_appointments (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references core.tenants(id),
  membership_id uuid not null,
  department_code text not null
    check (department_code in ('hr', 'sales', 'procurement', 'finance', 'inventory', 'projects', 'service')),
  role_id uuid not null,
  legal_entity_id uuid,
  branch_id uuid,
  assignment_id uuid,
  status text not null default 'active' check (status in ('active', 'revoked')),
  version bigint not null default 1 check (version between 1 and 9007199254740991),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references auth.users(id),
  updated_at timestamptz not null default clock_timestamp(),
  unique (tenant_id, id),
  foreign key (tenant_id, membership_id) references core.memberships(tenant_id, id),
  foreign key (tenant_id, role_id) references core.roles(tenant_id, id),
  foreign key (tenant_id, legal_entity_id) references core.legal_entities(tenant_id, id),
  foreign key (tenant_id, legal_entity_id, branch_id) references core.branches(tenant_id, legal_entity_id, id),
  -- Deferred: an appointment names its new assignment before inserting it, so
  -- the guard below can tell the appointment's own grant from any other.
  constraint organization_manager_appointments_assignment_fkey
    foreign key (tenant_id, assignment_id) references core.role_assignments(tenant_id, id)
    deferrable initially deferred,
  check (branch_id is null or legal_entity_id is not null),
  check ((status = 'active') = (assignment_id is not null))
);
create unique index organization_manager_appointments_active
  on core.organization_manager_appointments (tenant_id, membership_id, department_code) where status = 'active';
create unique index organization_manager_appointments_assignment
  on core.organization_manager_appointments (tenant_id, assignment_id);
create index organization_manager_appointments_member on core.organization_manager_appointments (tenant_id, membership_id);
create index organization_manager_appointments_role on core.organization_manager_appointments (tenant_id, role_id);
create index organization_manager_appointments_scope
  on core.organization_manager_appointments (tenant_id, legal_entity_id, branch_id);
create index organization_manager_appointments_created_by on core.organization_manager_appointments (created_by);
create index organization_manager_appointments_updated_by on core.organization_manager_appointments (updated_by);

create table core.organization_work_items (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references core.tenants(id),
  department_code text not null
    check (department_code in ('hr', 'sales', 'procurement', 'finance', 'inventory', 'projects', 'service')),
  kind text not null check (kind in ('task', 'profile_review', 'approval')),
  title text not null check (char_length(btrim(title)) between 1 and 200 and title !~ '[[:cntrl:]]'),
  detail text check (detail is null or char_length(btrim(detail)) between 1 and 2000),
  legal_entity_id uuid,
  branch_id uuid,
  source_type text check (source_type is null or source_type ~ '^[a-z][a-z0-9_.]{2,63}$'),
  source_id uuid,
  assignee_membership_id uuid,
  due_at timestamptz,
  status text not null default 'open' check (status in ('open', 'in_progress', 'done', 'cancelled')),
  outcome_note text check (outcome_note is null or char_length(btrim(outcome_note)) between 1 and 1000),
  version bigint not null default 1 check (version between 1 and 9007199254740991),
  created_by uuid not null references auth.users(id),
  created_at timestamptz not null default clock_timestamp(),
  updated_by uuid not null references auth.users(id),
  updated_at timestamptz not null default clock_timestamp(),
  closed_at timestamptz,
  unique (tenant_id, id),
  foreign key (tenant_id, legal_entity_id) references core.legal_entities(tenant_id, id),
  foreign key (tenant_id, legal_entity_id, branch_id) references core.branches(tenant_id, legal_entity_id, id),
  foreign key (tenant_id, assignee_membership_id) references core.memberships(tenant_id, id),
  check (branch_id is null or legal_entity_id is not null),
  check ((source_type is null) = (source_id is null)),
  check ((kind = 'task') = (source_type is null)),
  check ((status in ('done', 'cancelled')) = (closed_at is not null))
);
create unique index organization_work_items_open_source
  on core.organization_work_items (tenant_id, source_type, source_id)
  where source_id is not null and status in ('open', 'in_progress');
create index organization_work_items_queue on core.organization_work_items (tenant_id, department_code, status, due_at);
create index organization_work_items_scope on core.organization_work_items (tenant_id, legal_entity_id, branch_id);
create index organization_work_items_assignee on core.organization_work_items (tenant_id, assignee_membership_id);
create index organization_work_items_created_by on core.organization_work_items (created_by);
create index organization_work_items_updated_by on core.organization_work_items (updated_by);

-- Read and written only through the functions below.
alter table core.organization_manager_appointments enable row level security;
alter table core.organization_manager_appointments force row level security;
alter table core.organization_work_items enable row level security;
alter table core.organization_work_items force row level security;
revoke all on core.organization_manager_appointments, core.organization_work_items from public, anon, authenticated;

create function core.organization_member_is_administrator(p_tenant_id uuid, p_membership_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from core.role_assignments as a join core.roles as r on (r.tenant_id, r.id) = (a.tenant_id, a.role_id)
    where a.tenant_id = p_tenant_id and a.membership_id = p_membership_id
      and r.is_system and r.code in ('tenant_owner', 'tenant_admin')
  );
$$;

-- A display name without the member's email address.
create function core.organization_member_name(p_tenant_id uuid, p_membership_id uuid)
returns text language sql stable security definer set search_path = '' as $$
  select left(coalesce(l.display_name, nullif(btrim(u.raw_user_meta_data->>'full_name'), ''),
    u.raw_app_meta_data->>'jentra_username', l.username, 'Member'), 100)
  from core.memberships as m join auth.users as u on u.id = m.user_id
  left join core.organization_administrator_logins as l on (l.tenant_id, l.user_id) = (m.tenant_id, m.user_id)
  where m.tenant_id = p_tenant_id and m.id = p_membership_id;
$$;

create function core.organization_scope_valid(p_tenant_id uuid, p_legal_entity_id uuid, p_branch_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select (p_legal_entity_id is null and p_branch_id is null)
    or (p_legal_entity_id is not null
      and exists (select 1 from core.legal_entities
        where tenant_id = p_tenant_id and id = p_legal_entity_id and status = 'active')
      and (p_branch_id is null or exists (select 1 from core.branches
        where tenant_id = p_tenant_id and legal_entity_id = p_legal_entity_id and id = p_branch_id
          and status = 'active')));
$$;

-- The department role, or a custom role whose permissions all belong to the
-- department's module. Other system roles are never appointed.
create function core.organization_role_fits_department(p_tenant_id uuid, p_role_id uuid, p_department text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from core.roles as r where r.tenant_id = p_tenant_id and r.id = p_role_id
      and r.is_system = (r.code = 'department.' || p_department)
  ) and exists (
    select 1 from core.role_permissions where tenant_id = p_tenant_id and role_id = p_role_id
  ) and not exists (
    select 1 from core.role_permissions as rp join core.permissions as p on p.code = rp.permission_code
    where rp.tenant_id = p_tenant_id and rp.role_id = p_role_id
      and p.module is distinct from core.organization_department_module(p_department)
  );
$$;

-- Same role and permissions as api.organization_register_department_staff.
create function core.organization_department_role(p_tenant_id uuid, p_department text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_role_id uuid;
begin
  insert into core.roles (tenant_id, code, name, is_system)
    values (p_tenant_id, 'department.' || p_department,
      case p_department when 'hr' then 'HR manager' else initcap(p_department) || ' manager' end, true)
    on conflict (tenant_id, code) do nothing;
  select id into v_role_id from core.roles
    where tenant_id = p_tenant_id and code = 'department.' || p_department and is_system;
  if v_role_id is null then
    raise exception using errcode = '22023', message = 'APPOINTMENT_ROLE_INVALID';
  end if;
  insert into core.role_permissions (tenant_id, role_id, permission_code)
    select p_tenant_id, v_role_id, code from core.permissions
    where module = core.organization_department_module(p_department)
    on conflict (role_id, permission_code) do nothing;
  return v_role_id;
end;
$$;

create function core.organization_require_appointer(p_tenant_id uuid)
returns uuid language plpgsql stable security definer set search_path = '' as $$
begin
  if not (core.is_tenant_member(p_tenant_id) and core.organization_can_manage_staff(p_tenant_id, auth.uid())) then
    raise exception using errcode = '42501', message = 'Organization administrator required.';
  end if;
  return auth.uid();
end;
$$;

-- An active member who is not an organization administrator or a named
-- HR Manager or Employee App identity; a department account only for its
-- own department.
create function core.organization_check_appointment(
  p_tenant_id uuid, p_membership_id uuid, p_department text, p_role_id uuid,
  p_legal_entity_id uuid, p_branch_id uuid
) returns void language plpgsql stable security definer set search_path = '' as $$
declare v_user uuid;
begin
  select user_id into v_user from core.memberships
    where tenant_id = p_tenant_id and id = p_membership_id and status = 'active';
  if v_user is null or core.organization_member_is_administrator(p_tenant_id, p_membership_id)
      or exists (select 1 from people_private.managed_staff_identities where user_id = v_user)
      or exists (select 1 from core.organization_administrator_logins as l where l.user_id = v_user
        and (l.tenant_id <> p_tenant_id or l.department_code is distinct from p_department)) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_MEMBER_INVALID';
  end if;
  if not core.organization_scope_valid(p_tenant_id, p_legal_entity_id, p_branch_id) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_SCOPE_INVALID';
  end if;
  if not core.organization_role_fits_department(p_tenant_id, p_role_id, p_department) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_ROLE_INVALID';
  end if;
end;
$$;

-- Removes the member's other roles of the department's module, such as a
-- department account's tenant-wide role. A role that also carries another
-- module's permissions must be removed by an administrator first.
create function core.organization_clear_department_access(p_tenant_id uuid, p_membership_id uuid, p_department text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_module text := core.organization_department_module(p_department); v_removed jsonb;
begin
  if exists (
    select 1 from core.role_assignments as a
    where a.tenant_id = p_tenant_id and a.membership_id = p_membership_id
      and exists (select 1 from core.role_permissions as rp join core.permissions as p on p.code = rp.permission_code
        where (rp.tenant_id, rp.role_id) = (a.tenant_id, a.role_id) and p.module = v_module)
      and exists (select 1 from core.role_permissions as rp join core.permissions as p on p.code = rp.permission_code
        where (rp.tenant_id, rp.role_id) = (a.tenant_id, a.role_id) and p.module <> v_module)
  ) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_ACCESS_CONFLICT';
  end if;
  with removed as (
    delete from core.role_assignments as a
    where a.tenant_id = p_tenant_id and a.membership_id = p_membership_id
      and exists (select 1 from core.role_permissions as rp join core.permissions as p on p.code = rp.permission_code
        where (rp.tenant_id, rp.role_id) = (a.tenant_id, a.role_id) and p.module = v_module)
      and not exists (select 1 from core.organization_manager_appointments as ap
        where ap.tenant_id = a.tenant_id and ap.assignment_id = a.id)
    returning a.id, a.role_id, a.legal_entity_id, a.branch_id
  )
  select coalesce(jsonb_agg(to_jsonb(removed) order by removed.id), '[]'::jsonb) into v_removed from removed;
  return v_removed;
end;
$$;

create function core.organization_appointment_json(p core.organization_manager_appointments)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id', p.id, 'membership_id', p.membership_id, 'department', p.department_code,
    'role_id', p.role_id, 'legal_entity_id', p.legal_entity_id, 'branch_id', p.branch_id,
    'status', p.status, 'version', p.version);
$$;

-- While an appointment is active, the member holds its module's permissions
-- only through the appointment's own assignment, at the appointment's scope.
create function core.organization_guard_appointed_assignment()
returns trigger language plpgsql security definer set search_path = '' as $$
declare v_owner core.organization_manager_appointments;
begin
  select * into v_owner from core.organization_manager_appointments
    where tenant_id = new.tenant_id and assignment_id = new.id and status = 'active';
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
create trigger organization_guard_appointed_assignment before insert or update on core.role_assignments
  for each row execute function core.organization_guard_appointed_assignment();

-- An appointed role keeps only its department's permissions, and no other
-- role of an appointed member gains that department's permissions.
create function core.organization_guard_appointed_role()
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
      and core.organization_department_module(ap.department_code) = v_module
  ) then
    raise exception using errcode = '42501', message = 'APPOINTMENT_ROLE_PROTECTED';
  end if;
  return new;
end;
$$;
create trigger organization_guard_appointed_role before insert or update on core.role_permissions
  for each row execute function core.organization_guard_appointed_role();

create function api.organization_appointment_options(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform core.organization_require_appointer(p_tenant_id);
  return jsonb_build_object(
    'members', (select coalesce(jsonb_agg(jsonb_build_object(
        'membership_id', m.id, 'name', core.organization_member_name(m.tenant_id, m.id),
        'username', coalesce(l.username, u.raw_app_meta_data->>'jentra_username'), 'department', l.department_code
      ) order by core.organization_member_name(m.tenant_id, m.id), m.id), '[]'::jsonb)
      from core.memberships as m join auth.users as u on u.id = m.user_id
      left join core.organization_administrator_logins as l on (l.tenant_id, l.user_id) = (m.tenant_id, m.user_id)
      where m.tenant_id = p_tenant_id and m.status = 'active'
        and not core.organization_member_is_administrator(m.tenant_id, m.id)
        and not exists (select 1 from people_private.managed_staff_identities as s where s.user_id = m.user_id)
        and (l.user_id is null or l.department_code is not null)),
    'roles', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', r.id, 'code', r.code, 'name', r.name, 'department', d.code
      ) order by d.code, r.name, r.id), '[]'::jsonb)
      from core.roles as r
      cross join unnest(array['hr', 'sales', 'procurement', 'finance', 'inventory', 'projects', 'service']) as d(code)
      where r.tenant_id = p_tenant_id and core.organization_role_fits_department(p_tenant_id, r.id, d.code)),
    'companies', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', e.id, 'name', e.name, 'branches', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name)
          order by b.name, b.id), '[]'::jsonb) from core.branches as b
          where b.tenant_id = e.tenant_id and b.legal_entity_id = e.id and b.status = 'active')
      ) order by e.name, e.id), '[]'::jsonb)
      from core.legal_entities as e where e.tenant_id = p_tenant_id and e.status = 'active')
  );
end;
$$;

create function api.organization_manager_appointments(p_tenant_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform core.organization_require_appointer(p_tenant_id);
  return (select coalesce(jsonb_agg(core.organization_appointment_json(ap) || jsonb_build_object(
      'member_name', core.organization_member_name(ap.tenant_id, ap.membership_id),
      'role_name', r.name, 'company_name', e.name, 'branch_name', b.name, 'updated_at', ap.updated_at,
      'history', (select coalesce(jsonb_agg(jsonb_build_object('event_type', ev.event_type,
          'occurred_at', ev.occurred_at, 'before', ev.before_context, 'after', ev.after_context)
        order by ev.occurred_at, ev.id), '[]'::jsonb)
        from audit.events as ev where ev.tenant_id = ap.tenant_id
          and ev.aggregate_type = 'manager_appointment' and ev.aggregate_id = ap.id)
    ) order by ap.status, ap.department_code, core.organization_member_name(ap.tenant_id, ap.membership_id), ap.id),
    '[]'::jsonb)
    from core.organization_manager_appointments as ap
    join core.roles as r on (r.tenant_id, r.id) = (ap.tenant_id, ap.role_id)
    left join core.legal_entities as e on (e.tenant_id, e.id) = (ap.tenant_id, ap.legal_entity_id)
    left join core.branches as b on (b.tenant_id, b.id) = (ap.tenant_id, ap.branch_id)
    where ap.tenant_id = p_tenant_id);
end;
$$;

create function api.organization_appoint_manager(
  p_tenant_id uuid, p_membership_id uuid, p_department text,
  p_role_id uuid default null, p_legal_entity_id uuid default null, p_branch_id uuid default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := core.organization_require_appointer(p_tenant_id);
  v_assignment uuid := gen_random_uuid();
  v_role_id uuid;
  v_removed jsonb;
  v_appointment core.organization_manager_appointments;
begin
  perform 1 from core.tenants where id = p_tenant_id for update;
  if core.organization_department_module(p_department) is null then
    raise exception using errcode = '22023', message = 'APPOINTMENT_DEPARTMENT_INVALID';
  end if;
  v_role_id := coalesce(p_role_id, core.organization_department_role(p_tenant_id, p_department));
  perform core.organization_check_appointment(p_tenant_id, p_membership_id, p_department, v_role_id,
    p_legal_entity_id, p_branch_id);
  if exists (select 1 from core.organization_manager_appointments where tenant_id = p_tenant_id
      and membership_id = p_membership_id and department_code = p_department and status = 'active') then
    raise exception using errcode = '23505', message = 'APPOINTMENT_EXISTS';
  end if;
  v_removed := core.organization_clear_department_access(p_tenant_id, p_membership_id, p_department);
  insert into core.organization_manager_appointments (tenant_id, membership_id, department_code, role_id,
    legal_entity_id, branch_id, assignment_id, created_by, updated_by)
  values (p_tenant_id, p_membership_id, p_department, v_role_id, p_legal_entity_id, p_branch_id,
    v_assignment, v_actor, v_actor)
  returning * into v_appointment;
  insert into core.role_assignments (id, tenant_id, membership_id, role_id, legal_entity_id, branch_id, created_by)
    values (v_assignment, p_tenant_id, p_membership_id, v_role_id, p_legal_entity_id, p_branch_id, v_actor);
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, before_context, after_context, occurred_at)
  values (p_tenant_id, v_actor, gen_random_uuid(), 'organization.manager_appointed', 'manager_appointment',
    v_appointment.id, p_legal_entity_id, p_branch_id, jsonb_build_object('removed_assignments', v_removed),
    core.organization_appointment_json(v_appointment), clock_timestamp());
  return core.organization_appointment_json(v_appointment);
end;
$$;

create function core.organization_locked_appointment(p_tenant_id uuid, p_appointment_id uuid, p_expected_version bigint)
returns core.organization_manager_appointments language plpgsql security definer set search_path = '' as $$
declare v_appointment core.organization_manager_appointments;
begin
  perform 1 from core.tenants where id = p_tenant_id for update;
  select * into v_appointment from core.organization_manager_appointments
    where tenant_id = p_tenant_id and id = p_appointment_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'APPOINTMENT_NOT_FOUND';
  end if;
  if v_appointment.status <> 'active' then
    raise exception using errcode = '22023', message = 'APPOINTMENT_REVOKED';
  end if;
  if v_appointment.version is distinct from p_expected_version then
    raise exception using errcode = '40001', message = 'APPOINTMENT_VERSION_CONFLICT';
  end if;
  return v_appointment;
end;
$$;

create function api.organization_change_appointment(
  p_tenant_id uuid, p_appointment_id uuid, p_expected_version bigint,
  p_role_id uuid default null, p_legal_entity_id uuid default null, p_branch_id uuid default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := core.organization_require_appointer(p_tenant_id);
  v_appointment core.organization_manager_appointments :=
    core.organization_locked_appointment(p_tenant_id, p_appointment_id, p_expected_version);
  v_before jsonb := core.organization_appointment_json(v_appointment);
  v_previous uuid := v_appointment.assignment_id;
  v_assignment uuid := gen_random_uuid();
  v_role_id uuid;
begin
  v_role_id := coalesce(p_role_id, core.organization_department_role(p_tenant_id, v_appointment.department_code));
  perform core.organization_check_appointment(p_tenant_id, v_appointment.membership_id,
    v_appointment.department_code, v_role_id, p_legal_entity_id, p_branch_id);
  if (v_role_id, p_legal_entity_id, p_branch_id)
      is not distinct from (v_appointment.role_id, v_appointment.legal_entity_id, v_appointment.branch_id) then
    raise exception using errcode = '22023', message = 'APPOINTMENT_UNCHANGED';
  end if;
  update core.organization_manager_appointments set role_id = v_role_id, legal_entity_id = p_legal_entity_id,
    branch_id = p_branch_id, assignment_id = v_assignment, version = version + 1,
    updated_by = v_actor, updated_at = clock_timestamp()
  where tenant_id = p_tenant_id and id = p_appointment_id
  returning * into v_appointment;
  delete from core.role_assignments where tenant_id = p_tenant_id and id = v_previous;
  insert into core.role_assignments (id, tenant_id, membership_id, role_id, legal_entity_id, branch_id, created_by)
    values (v_assignment, p_tenant_id, v_appointment.membership_id, v_role_id, p_legal_entity_id, p_branch_id, v_actor);
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, before_context, after_context, occurred_at)
  values (p_tenant_id, v_actor, gen_random_uuid(), 'organization.manager_appointment_changed', 'manager_appointment',
    v_appointment.id, p_legal_entity_id, p_branch_id, v_before, core.organization_appointment_json(v_appointment), clock_timestamp());
  return core.organization_appointment_json(v_appointment);
end;
$$;

-- Revoking removes the member's access to the department. Appoint again to
-- restore it.
create function api.organization_revoke_appointment(p_tenant_id uuid, p_appointment_id uuid, p_expected_version bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := core.organization_require_appointer(p_tenant_id);
  v_appointment core.organization_manager_appointments :=
    core.organization_locked_appointment(p_tenant_id, p_appointment_id, p_expected_version);
  v_before jsonb := core.organization_appointment_json(v_appointment);
  v_previous uuid := v_appointment.assignment_id;
begin
  update core.organization_manager_appointments set status = 'revoked', assignment_id = null,
    version = version + 1, updated_by = v_actor, updated_at = clock_timestamp()
  where tenant_id = p_tenant_id and id = p_appointment_id
  returning * into v_appointment;
  delete from core.role_assignments where tenant_id = p_tenant_id and id = v_previous;
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, before_context, after_context, occurred_at)
  values (p_tenant_id, v_actor, gen_random_uuid(), 'organization.manager_appointment_revoked', 'manager_appointment',
    v_appointment.id, (v_before->>'legal_entity_id')::uuid, (v_before->>'branch_id')::uuid, v_before,
    core.organization_appointment_json(v_appointment), clock_timestamp());
  return core.organization_appointment_json(v_appointment);
end;
$$;

-- Action queue. A member works a department's items at the scope where they
-- hold its queue permission; organization administrators work every item.
create function core.organization_can_work(p_tenant_id uuid, p_department text, p_legal_entity_id uuid, p_branch_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select core.is_tenant_member(p_tenant_id) and (core.organization_can_manage_staff(p_tenant_id, auth.uid())
    or core.has_permission(p_tenant_id, core.organization_department_module(p_department) || '.queue.work',
      p_legal_entity_id, p_branch_id));
$$;

create function core.organization_member_can_work(
  p_tenant_id uuid, p_membership_id uuid, p_department text, p_legal_entity_id uuid, p_branch_id uuid
) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from core.memberships as m
    where m.tenant_id = p_tenant_id and m.id = p_membership_id and m.status = 'active'
      and (core.organization_can_manage_staff(p_tenant_id, m.user_id) or exists (
        select 1 from core.role_assignments as a
        join core.role_permissions as rp on (rp.tenant_id, rp.role_id) = (a.tenant_id, a.role_id)
        where (a.tenant_id, a.membership_id) = (m.tenant_id, m.id)
          and rp.permission_code = core.organization_department_module(p_department) || '.queue.work'
          and (a.legal_entity_id is null or a.legal_entity_id = p_legal_entity_id)
          and (a.branch_id is null or a.branch_id = p_branch_id)
      ))
  );
$$;

create function core.organization_work_item_json(p core.organization_work_items)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('source', 'work_item', 'id', p.id, 'kind', p.kind, 'department', p.department_code,
    'title', p.title, 'detail', p.detail, 'legal_entity_id', p.legal_entity_id, 'branch_id', p.branch_id,
    'assignee_membership_id', p.assignee_membership_id, 'due_at', p.due_at, 'status', p.status,
    'outcome_note', p.outcome_note, 'version', p.version, 'source_type', p.source_type, 'source_id', p.source_id,
    'decide_in', case when p.kind = 'task' then 'queue' else 'source' end);
$$;

create function core.organization_audit_work_item(
  p_actor_id uuid, p_event_type text, p_before jsonb, p_item core.organization_work_items
) returns void language sql security definer set search_path = '' as $$
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, before_context, after_context, occurred_at)
  values (p_item.tenant_id, p_actor_id, gen_random_uuid(), p_event_type, 'work_item', p_item.id,
    p_item.legal_entity_id, p_item.branch_id, p_before, core.organization_work_item_json(p_item), clock_timestamp());
$$;

-- Producers such as Phase 3 enrollment open and close items for records that
-- are decided by their own command. Not callable by clients.
create function core.organization_open_work_item(
  p_tenant_id uuid, p_department text, p_kind text, p_title text, p_legal_entity_id uuid, p_branch_id uuid,
  p_source_type text, p_source_id uuid, p_due_at timestamptz, p_actor_id uuid
) returns uuid language plpgsql security definer set search_path = '' as $$
declare v_item core.organization_work_items;
begin
  if p_kind is null or p_kind not in ('profile_review', 'approval')
      or core.organization_department_module(p_department) is null
      or not core.organization_scope_valid(p_tenant_id, p_legal_entity_id, p_branch_id) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_INVALID';
  end if;
  select * into v_item from core.organization_work_items
    where tenant_id = p_tenant_id and source_type = p_source_type and source_id = p_source_id
      and status in ('open', 'in_progress');
  if found then return v_item.id; end if;
  insert into core.organization_work_items (tenant_id, department_code, kind, title, legal_entity_id, branch_id,
    source_type, source_id, due_at, created_by, updated_by)
  values (p_tenant_id, p_department, p_kind, btrim(p_title), p_legal_entity_id, p_branch_id,
    p_source_type, p_source_id, p_due_at, p_actor_id, p_actor_id)
  returning * into v_item;
  perform core.organization_audit_work_item(p_actor_id, 'organization.work_item_opened', null, v_item);
  return v_item.id;
end;
$$;

create function core.organization_close_work_item(
  p_tenant_id uuid, p_source_type text, p_source_id uuid, p_status text, p_actor_id uuid
) returns boolean language plpgsql security definer set search_path = '' as $$
declare v_item core.organization_work_items; v_before jsonb;
begin
  if p_status is null or p_status not in ('done', 'cancelled') then
    raise exception using errcode = '22023', message = 'WORK_ITEM_TRANSITION_INVALID';
  end if;
  select * into v_item from core.organization_work_items
    where tenant_id = p_tenant_id and source_type = p_source_type and source_id = p_source_id
      and status in ('open', 'in_progress') for update;
  if not found then return false; end if;
  v_before := core.organization_work_item_json(v_item);
  update core.organization_work_items set status = p_status, closed_at = clock_timestamp(), version = version + 1,
    updated_by = p_actor_id, updated_at = clock_timestamp()
  where id = v_item.id returning * into v_item;
  perform core.organization_audit_work_item(p_actor_id, 'organization.work_item_closed', v_before, v_item);
  return true;
end;
$$;

create function api.organization_create_work_item(
  p_tenant_id uuid, p_department text, p_title text, p_detail text default null,
  p_legal_entity_id uuid default null, p_branch_id uuid default null,
  p_assignee_membership_id uuid default null, p_due_at timestamptz default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_actor uuid := auth.uid(); v_item core.organization_work_items;
begin
  if core.organization_department_module(p_department) is null or p_title is null
      or char_length(btrim(p_title)) not between 1 and 200 or p_title ~ '[[:cntrl:]]'
      or (p_detail is not null and char_length(btrim(p_detail)) > 2000) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_INVALID';
  end if;
  if not core.organization_can_work(p_tenant_id, p_department, p_legal_entity_id, p_branch_id) then
    raise exception using errcode = '42501', message = 'WORK_ITEM_ACCESS_DENIED';
  end if;
  if not core.organization_scope_valid(p_tenant_id, p_legal_entity_id, p_branch_id) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_SCOPE_INVALID';
  end if;
  if p_assignee_membership_id is not null and not core.organization_member_can_work(p_tenant_id,
      p_assignee_membership_id, p_department, p_legal_entity_id, p_branch_id) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_ASSIGNEE_INVALID';
  end if;
  insert into core.organization_work_items (tenant_id, department_code, kind, title, detail, legal_entity_id,
    branch_id, assignee_membership_id, due_at, created_by, updated_by)
  values (p_tenant_id, p_department, 'task', btrim(p_title), nullif(btrim(p_detail), ''), p_legal_entity_id,
    p_branch_id, p_assignee_membership_id, p_due_at, v_actor, v_actor)
  returning * into v_item;
  perform core.organization_audit_work_item(v_actor, 'organization.work_item_created', null, v_item);
  return core.organization_work_item_json(v_item);
end;
$$;

-- The caller must be able to work the item. A missing item and one outside
-- the caller's scope give the same answer.
create function core.organization_locked_work_item(p_tenant_id uuid, p_item_id uuid, p_expected_version bigint)
returns core.organization_work_items language plpgsql security definer set search_path = '' as $$
declare v_item core.organization_work_items;
begin
  select * into v_item from core.organization_work_items where tenant_id = p_tenant_id and id = p_item_id for update;
  if not found or not core.organization_can_work(p_tenant_id, v_item.department_code,
      v_item.legal_entity_id, v_item.branch_id) then
    raise exception using errcode = '42501', message = 'WORK_ITEM_ACCESS_DENIED';
  end if;
  if v_item.status not in ('open', 'in_progress') then
    raise exception using errcode = '22023', message = 'WORK_ITEM_CLOSED';
  end if;
  if v_item.version is distinct from p_expected_version then
    raise exception using errcode = '40001', message = 'WORK_ITEM_VERSION_CONFLICT';
  end if;
  return v_item;
end;
$$;

create function api.organization_assign_work_item(
  p_tenant_id uuid, p_item_id uuid, p_expected_version bigint,
  p_assignee_membership_id uuid default null, p_due_at timestamptz default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_item core.organization_work_items := core.organization_locked_work_item(p_tenant_id, p_item_id, p_expected_version);
  v_before jsonb := core.organization_work_item_json(v_item);
begin
  if p_assignee_membership_id is not null and not core.organization_member_can_work(p_tenant_id,
      p_assignee_membership_id, v_item.department_code, v_item.legal_entity_id, v_item.branch_id) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_ASSIGNEE_INVALID';
  end if;
  update core.organization_work_items set assignee_membership_id = p_assignee_membership_id, due_at = p_due_at,
    version = version + 1, updated_by = v_actor, updated_at = clock_timestamp()
  where id = v_item.id returning * into v_item;
  perform core.organization_audit_work_item(v_actor, 'organization.work_item_assigned', v_before, v_item);
  return core.organization_work_item_json(v_item);
end;
$$;

-- Only tasks are decided here. Profile reviews and approvals close through
-- their source commands, which keep their own approval rules.
create function api.organization_decide_work_item(
  p_tenant_id uuid, p_item_id uuid, p_expected_version bigint, p_status text, p_note text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor uuid := auth.uid();
  v_item core.organization_work_items := core.organization_locked_work_item(p_tenant_id, p_item_id, p_expected_version);
  v_before jsonb := core.organization_work_item_json(v_item);
begin
  if v_item.kind <> 'task' then
    raise exception using errcode = '42501', message = 'WORK_ITEM_DECIDED_AT_SOURCE';
  end if;
  if p_status is null or p_status not in ('in_progress', 'done', 'cancelled')
      or (p_status = 'in_progress' and v_item.status <> 'open')
      or (p_note is not null and char_length(btrim(p_note)) > 1000) then
    raise exception using errcode = '22023', message = 'WORK_ITEM_TRANSITION_INVALID';
  end if;
  update core.organization_work_items set status = p_status, outcome_note = nullif(btrim(p_note), ''),
    closed_at = case when p_status in ('done', 'cancelled') then clock_timestamp() end,
    version = version + 1, updated_by = v_actor, updated_at = clock_timestamp()
  where id = v_item.id returning * into v_item;
  perform core.organization_audit_work_item(v_actor, 'organization.work_item_decided', v_before, v_item);
  return core.organization_work_item_json(v_item);
end;
$$;

create function core.organization_approval_department(p_document_type text)
returns text language sql immutable set search_path = '' as $$
  select case
    when p_document_type in ('sales_quotation', 'crm_lead', 'crm_opportunity') then 'sales'
    when p_document_type in ('purchase_order', 'purchase_requisition') then 'procurement'
    when p_document_type in ('manual_journal', 'payment_proposal') then 'finance'
    when p_document_type in ('inventory_disposition', 'stock_count', 'stock_opening') then 'inventory'
  end;
$$;

-- Work items, submitted leave requests and workflow approvals the caller can
-- act on, overdue first. Approvals are listed only: they are decided in their
-- own workspaces.
create function api.organization_action_queue(p_tenant_id uuid, p_include_closed boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_actor uuid := auth.uid(); v_admin boolean; v_items jsonb;
begin
  if not core.is_tenant_member(p_tenant_id) then
    raise exception using errcode = '42501', message = 'WORK_ITEM_ACCESS_DENIED';
  end if;
  v_admin := core.organization_can_manage_staff(p_tenant_id, v_actor);
  with entries as (
    select 'work_item' as source, w.id, w.kind, w.department_code as department, w.title,
      w.legal_entity_id, w.branch_id, w.assignee_membership_id, coalesce(am.user_id = v_actor, false) as assigned_to_me,
      w.due_at, w.status, w.version, w.source_type, w.source_id, w.created_at,
      case when w.kind = 'task' then 'queue' else 'source' end as decide_in
    from core.organization_work_items as w
    left join core.memberships as am on (am.tenant_id, am.id) = (w.tenant_id, w.assignee_membership_id)
    where w.tenant_id = p_tenant_id and (p_include_closed or w.status in ('open', 'in_progress'))
      and (v_admin or core.has_permission(p_tenant_id,
        core.organization_department_module(w.department_code) || '.queue.work', w.legal_entity_id, w.branch_id))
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
      and (a.assigned_to = v_actor
        or core.has_permission(p_tenant_id, 'workflow.approvals.decide', a.legal_entity_id, a.branch_id))
  ), page as (
    select e.*, coalesce(e.due_at < statement_timestamp() and e.status in ('open', 'in_progress', 'submitted'), false)
      as overdue
    from entries as e
    order by overdue desc, e.due_at nulls last, e.created_at, e.id
    limit 500
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'source', x.source, 'id', x.id, 'kind', x.kind, 'department', x.department, 'title', x.title,
      'legal_entity_id', x.legal_entity_id, 'branch_id', x.branch_id, 'branch_name', b.name,
      'assignee_membership_id', x.assignee_membership_id,
      'assignee_name', case when x.assignee_membership_id is not null
        then core.organization_member_name(p_tenant_id, x.assignee_membership_id) end,
      'assigned_to_me', x.assigned_to_me, 'due_at', x.due_at, 'status', x.status, 'overdue', x.overdue,
      'version', x.version, 'source_type', x.source_type, 'source_id', x.source_id, 'decide_in', x.decide_in,
      'created_at', x.created_at
    ) order by x.overdue desc, x.due_at nulls last, x.created_at, x.id), '[]'::jsonb)
  into v_items
  from page as x left join core.branches as b on (b.tenant_id, b.id) = (p_tenant_id, x.branch_id);
  return jsonb_build_object('tenant_id', p_tenant_id, 'generated_at', statement_timestamp(), 'items', v_items);
end;
$$;

revoke all on function core.organization_department_module(text), core.organization_member_is_administrator(uuid, uuid),
  core.organization_member_name(uuid, uuid), core.organization_scope_valid(uuid, uuid, uuid),
  core.organization_role_fits_department(uuid, uuid, text), core.organization_department_role(uuid, text),
  core.organization_require_appointer(uuid),
  core.organization_check_appointment(uuid, uuid, text, uuid, uuid, uuid),
  core.organization_clear_department_access(uuid, uuid, text),
  core.organization_appointment_json(core.organization_manager_appointments),
  core.organization_guard_appointed_assignment(), core.organization_guard_appointed_role(),
  core.organization_locked_appointment(uuid, uuid, bigint),
  core.organization_can_work(uuid, text, uuid, uuid), core.organization_member_can_work(uuid, uuid, text, uuid, uuid),
  core.organization_work_item_json(core.organization_work_items),
  core.organization_audit_work_item(uuid, text, jsonb, core.organization_work_items),
  core.organization_open_work_item(uuid, text, text, text, uuid, uuid, text, uuid, timestamptz, uuid),
  core.organization_close_work_item(uuid, text, uuid, text, uuid),
  core.organization_locked_work_item(uuid, uuid, bigint), core.organization_approval_department(text)
  from public, anon, authenticated;

revoke all on function api.organization_appointment_options(uuid), api.organization_manager_appointments(uuid),
  api.organization_appoint_manager(uuid, uuid, text, uuid, uuid, uuid),
  api.organization_change_appointment(uuid, uuid, bigint, uuid, uuid, uuid),
  api.organization_revoke_appointment(uuid, uuid, bigint), api.organization_action_queue(uuid, boolean),
  api.organization_create_work_item(uuid, text, text, text, uuid, uuid, uuid, timestamptz),
  api.organization_assign_work_item(uuid, uuid, bigint, uuid, timestamptz),
  api.organization_decide_work_item(uuid, uuid, bigint, text, text)
  from public, anon, authenticated;
grant execute on function api.organization_appointment_options(uuid), api.organization_manager_appointments(uuid),
  api.organization_appoint_manager(uuid, uuid, text, uuid, uuid, uuid),
  api.organization_change_appointment(uuid, uuid, bigint, uuid, uuid, uuid),
  api.organization_revoke_appointment(uuid, uuid, bigint), api.organization_action_queue(uuid, boolean),
  api.organization_create_work_item(uuid, text, text, text, uuid, uuid, uuid, timestamptz),
  api.organization_assign_work_item(uuid, uuid, bigint, uuid, timestamptz),
  api.organization_decide_work_item(uuid, uuid, bigint, text, text)
  to authenticated;

-- Organization lifecycle guards cover every tenant-scoped table.
do $$
begin
  if to_regprocedure('organization_lifecycle.install_write_guards()') is not null then
    perform organization_lifecycle.install_write_guards();
  end if;
end;
$$;

notify pgrst, 'reload schema';
