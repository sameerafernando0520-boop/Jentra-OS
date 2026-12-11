-- CANDIDATE ONLY. Not installed on any hosted database. Applies after every
-- candidate installed on 18 November 2026 (supabase/migrations) and after
-- 20261201120000_identity_tables_force_rls.sql. Needs People, Field Sales,
-- organization control and company administration installed.
--
-- Mobile enrollment for the Jentra Employee and Jentra Sales apps
-- (docs/development/next-release-plan.md, section 3 items 1-7, Phase 3).
--
-- 1. Shared login. Each organization has at most one enrollment login per app.
--    It is an enrollment key, not an account: the mobile-enrollment edge
--    function checks it against a bcrypt hash and receives a 30-minute
--    enrollment ticket. It never creates a session or opens data. Five wrong
--    passwords lock it for 15 minutes. Setting a new password rotates it:
--    outstanding tickets stop working, approved phones are not affected.
-- 2. Requests. A person submits a display name (kept apart from the official
--    HR name), a photo in the private bucket, an optional employee or mobile
--    number, the phone's public key and device details. The server keeps a
--    hash of the request secret it returns, so only that phone reads the
--    status. One open request per phone: a retry, a duplicate or a
--    resubmission after "returned" updates the same request.
-- 3. Review. A reviewer of the request's branch approves (linking a current
--    roster employee and a branch), returns with a note, or rejects. A person
--    has at most one approved phone per app.
-- 4. Identity. On the phone's first signed-challenge sign-in the edge function
--    creates a passwordless Auth user and binds it here: a membership, the
--    existing Employee App self-service role with an accepted HR account link
--    (Employee app), or a Field Sales principal with the field rep role (Sales
--    app). The current Employee and Field Sales APIs then work unchanged.
-- 5. Revocation. One action (phone change, branch change, exit, rejection or
--    other) revokes the membership and the HR link and ends the identity's
--    sessions. Permission checks fail at once.
-- 6. Photos (PDPA No. 9 of 2022). Private bucket, no client storage access;
--    reviewers get short-lived signed URLs through the edge function after the
--    photo RPC checks their scope. Photos of returned and rejected requests,
--    and photos replaced by a resubmission, are deleted after 30 days.
-- 7. Branch scope. Review permissions are checked with core.has_permission at
--    the request's branch, so a role assignment scoped to one branch sees and
--    decides only that branch's requests. The shared login is organization
--    wide and needs an organization-level grant.

create schema mobile_enrollment;
revoke all on schema mobile_enrollment from public, anon, authenticated, service_role;
alter default privileges in schema mobile_enrollment revoke execute on functions from public;

insert into core.permissions (code, module, description, privileged) values
  ('people.enrollment.manage', 'people', 'Set and rotate the Employee app shared enrollment login.', true),
  ('people.enrollment.review', 'people', 'Review Employee app enrollment requests and approved phones.', true),
  ('sales.field.enrollment.manage', 'sales', 'Set and rotate the Sales app shared enrollment login.', true),
  ('sales.field.enrollment.review', 'sales', 'Review Sales app enrollment requests and approved phones.', true)
on conflict (code) do nothing;

-- Owners, and existing HR and Sales department roles (which hold every
-- permission of their module), receive the new permissions of their module.
insert into core.role_permissions (tenant_id, role_id, permission_code)
select r.tenant_id, r.id, p.code from core.roles as r
join core.permissions as p on p.code in ('people.enrollment.manage', 'people.enrollment.review',
  'sales.field.enrollment.manage', 'sales.field.enrollment.review')
where r.is_system and (r.code = 'tenant_owner'
  or (r.code = 'department.hr' and p.module = 'people')
  or (r.code = 'department.sales' and p.module = 'sales'))
on conflict do nothing;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('jentra-enrollment-photos', 'jentra-enrollment-photos', false, 2097152, array['image/jpeg']);

-- Tables -------------------------------------------------------------------

create table mobile_enrollment.logins (
  tenant_id uuid not null references core.tenants(id),
  app text not null check (app in ('employee', 'sales')),
  username text not null check (username ~ '^[a-z0-9][a-z0-9._-]{3,47}$'),
  password_hash text not null check (password_hash ~ '^\$2[abxy]\$[0-9]{2}\$'),
  generation uuid not null default gen_random_uuid(),
  failed_attempts integer not null default 0 check (failed_attempts between 0 and 5),
  locked_until timestamptz,
  rotated_by uuid not null references auth.users(id),
  rotated_at timestamptz not null default statement_timestamp(),
  version bigint not null default 1 check (version > 0),
  primary key (tenant_id, app),
  unique (app, username)
);

create table mobile_enrollment.tickets (
  ticket_hash text primary key check (ticket_hash ~ '^[0-9a-f]{64}$'),
  tenant_id uuid not null,
  app text not null,
  generation uuid not null,
  expires_at timestamptz not null,
  foreign key (tenant_id, app) references mobile_enrollment.logins(tenant_id, app) on delete cascade
);
create index tickets_login_idx on mobile_enrollment.tickets(tenant_id, app);

create table mobile_enrollment.requests (
  id uuid primary key default gen_random_uuid(),
  tenant_id uuid not null references core.tenants(id),
  app text not null check (app in ('employee', 'sales')),
  legal_entity_id uuid not null,
  branch_id uuid not null,
  display_name text not null check (char_length(display_name) between 1 and 80
    and display_name = btrim(display_name) and display_name !~ '[[:cntrl:]]'),
  photo_path text check (photo_path ~ '^(employee|sales)/[0-9a-f]{64}/[0-9a-f-]{36}\.jpg$'),
  employee_number text check (employee_number ~ '^[A-Za-z0-9_-]{1,32}$'),
  mobile_number text check (mobile_number ~ '^\+?[0-9]{7,15}$'),
  device_public_key text not null check (char_length(device_public_key) between 40 and 400
    and device_public_key ~ '^[A-Za-z0-9+/]+={0,2}$'),
  device_fingerprint text not null check (device_fingerprint ~ '^[0-9a-f]{64}$'),
  device_info jsonb not null default '{}',
  secret_hash text not null check (secret_hash ~ '^[0-9a-f]{64}$'),
  client_submission_id uuid not null,
  submissions integer not null default 1 check (submissions > 0),
  status text not null default 'pending' check (status in ('pending', 'returned', 'approved', 'rejected', 'revoked')),
  review_note text check (char_length(review_note) between 1 and 500),
  employee_id uuid,
  approved_legal_entity_id uuid,
  approved_branch_id uuid,
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  user_id uuid unique references auth.users(id),
  membership_id uuid,
  link_id uuid,
  revoked_reason text check (revoked_reason in ('phone_change', 'branch_change', 'exit', 'rejection', 'other')),
  revoked_by uuid references auth.users(id),
  revoked_at timestamptz,
  last_sign_in_at timestamptz,
  photo_deleted_at timestamptz,
  submitted_at timestamptz not null default statement_timestamp(),
  created_at timestamptz not null default statement_timestamp(),
  updated_at timestamptz not null default statement_timestamp(),
  version bigint not null default 1 check (version > 0),
  foreign key (tenant_id, legal_entity_id, branch_id) references core.branches(tenant_id, legal_entity_id, id),
  foreign key (tenant_id, approved_legal_entity_id, employee_id) references people.employees(tenant_id, legal_entity_id, id),
  foreign key (tenant_id, approved_legal_entity_id, approved_branch_id)
    references core.branches(tenant_id, legal_entity_id, id),
  check ((status in ('approved', 'revoked')) = (employee_id is not null and approved_branch_id is not null)),
  check (status = 'pending' or (decided_by is not null and decided_at is not null)),
  check ((status = 'revoked') = (revoked_at is not null and revoked_reason is not null and revoked_by is not null)),
  check (user_id is not null or (membership_id is null and link_id is null)),
  check (jsonb_typeof(device_info) = 'object')
);
-- One open request per phone and app in an organization.
create unique index requests_open_device_idx on mobile_enrollment.requests(tenant_id, app, device_fingerprint)
  where status in ('pending', 'returned', 'approved');
-- One approved phone per person and app.
create unique index requests_approved_person_idx on mobile_enrollment.requests(tenant_id, app, employee_id)
  where status = 'approved';
create index requests_queue_idx on mobile_enrollment.requests(tenant_id, app, status, submitted_at, id);

create table mobile_enrollment.challenges (
  id uuid primary key default gen_random_uuid(),
  request_id uuid not null references mobile_enrollment.requests(id) on delete cascade,
  nonce text not null check (nonce ~ '^[0-9a-f]{64}$'),
  expires_at timestamptz not null,
  used_at timestamptz,
  created_at timestamptz not null default clock_timestamp()
);
create index challenges_request_idx on mobile_enrollment.challenges(request_id);

-- Submissions have no Auth actor, so the enrollment trail is kept here.
-- Staff decisions are also written to audit.events.
create table mobile_enrollment.events (
  id bigint generated always as identity primary key,
  tenant_id uuid not null references core.tenants(id),
  app text not null,
  request_id uuid references mobile_enrollment.requests(id) on delete cascade,
  event_type text not null,
  actor_id uuid references auth.users(id),
  device_info jsonb,
  detail jsonb not null default '{}',
  occurred_at timestamptz not null default clock_timestamp()
);
create index events_request_idx on mobile_enrollment.events(request_id, id);

create table mobile_enrollment.photo_purge_queue (
  path text primary key check (path ~ '^(employee|sales)/[0-9a-f]{64}/[0-9a-f-]{36}\.jpg$'),
  tenant_id uuid not null references core.tenants(id),
  due_at timestamptz not null
);

alter table mobile_enrollment.logins enable row level security;
alter table mobile_enrollment.logins force row level security;
alter table mobile_enrollment.tickets enable row level security;
alter table mobile_enrollment.tickets force row level security;
alter table mobile_enrollment.requests enable row level security;
alter table mobile_enrollment.requests force row level security;
alter table mobile_enrollment.challenges enable row level security;
alter table mobile_enrollment.challenges force row level security;
alter table mobile_enrollment.events enable row level security;
alter table mobile_enrollment.events force row level security;
alter table mobile_enrollment.photo_purge_queue enable row level security;
alter table mobile_enrollment.photo_purge_queue force row level security;
revoke all on all tables in schema mobile_enrollment from public, anon, authenticated, service_role;
-- Organization lifecycle freezes writes to every tenant-scoped table.
select organization_lifecycle.install_write_guards();

-- Helpers ------------------------------------------------------------------

create function mobile_enrollment.permission(p_app text, p_kind text)
returns text language sql immutable set search_path = '' as $$
  select case p_app when 'employee' then 'people.enrollment.' when 'sales' then 'sales.field.enrollment.' end
    || case when p_kind in ('manage', 'review') then p_kind end;
$$;

create function mobile_enrollment.available(p_tenant_id uuid, p_app text)
returns boolean language sql stable security definer set search_path = '' as $$
  select p_app in ('employee', 'sales') and core.organization_business_available(p_tenant_id)
    and billing.organization_module_enabled(p_tenant_id,
      case p_app when 'employee' then 'module.people' else 'module.field_sales' end);
$$;

create function mobile_enrollment.alias(p_request_id uuid)
returns text language sql immutable set search_path = '' as $$
  select 'device.' || replace(p_request_id::text, '-', '') || '@enrollment.jentra.invalid';
$$;

create function mobile_enrollment.record(p_request mobile_enrollment.requests, p_event text,
  p_actor uuid, p_detail jsonb default '{}')
returns void language sql security definer set search_path = '' as $$
  insert into mobile_enrollment.events (tenant_id, app, request_id, event_type, actor_id, device_info, detail)
  values (p_request.tenant_id, p_request.app, p_request.id, p_event, p_actor,
    case when p_actor is null then p_request.device_info end, coalesce(p_detail, '{}'));
$$;

-- Staff calls need a live Auth session with MFA, the app's module, and the
-- permission at the given scope (null scope = an organization-level grant).
create function mobile_enrollment.require_staff(p_tenant_id uuid, p_app text, p_kind text,
  p_entity_id uuid, p_branch_id uuid, p_any_scope boolean default false)
returns void language plpgsql stable security definer set search_path = '' as $$
declare v_session uuid;
begin
  if p_app is null or p_app not in ('employee', 'sales') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_APP_INVALID';
  end if;
  if auth.uid() is null or coalesce(auth.jwt()->>'session_id', '') !~*
      '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SESSION_REQUIRED';
  end if;
  v_session := (auth.jwt()->>'session_id')::uuid;
  if not exists (select 1 from auth.sessions as s where s.id = v_session and s.user_id = auth.uid()
      and (s.not_after is null or s.not_after > clock_timestamp())) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SESSION_REQUIRED';
  end if;
  if coalesce(auth.jwt()->>'aal', 'aal1') <> 'aal2' then
    raise exception using errcode = '42501', message = 'ENROLLMENT_MFA_REQUIRED';
  end if;
  if not (case when p_any_scope then exists (select 1 from core.list_capabilities(p_tenant_id) as c
        where c.permission_code = mobile_enrollment.permission(p_app, p_kind))
      else core.has_permission(p_tenant_id, mobile_enrollment.permission(p_app, p_kind), p_entity_id, p_branch_id) end) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_FORBIDDEN';
  end if;
  if not mobile_enrollment.available(p_tenant_id, p_app) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_MODULE_REQUIRED';
  end if;
end;
$$;

create function mobile_enrollment.require_seat(p_tenant_id uuid)
returns void language plpgsql stable security definer set search_path = '' as $$
declare v_seats integer;
begin
  select max(s.seats) into v_seats from billing.tenant_subscriptions as s
    where s.tenant_id = p_tenant_id and s.status in ('active', 'trialing');
  if v_seats is null or (select count(*) from core.memberships as m
      where m.tenant_id = p_tenant_id and m.status in ('active', 'invited')) >= v_seats then
    raise exception using errcode = '22023', message = 'ENROLLMENT_SEATS_UNAVAILABLE';
  end if;
end;
$$;

-- An approved phone may sign in while its organization, module and roster
-- employment are current and, once bound, its membership and HR link are.
create function mobile_enrollment.device_ready(r mobile_enrollment.requests)
returns boolean language sql stable security definer set search_path = '' as $$
  select r.status = 'approved' and mobile_enrollment.available(r.tenant_id, r.app)
    and people_private.managed_employee_is_current(r.tenant_id, r.approved_legal_entity_id,
      r.approved_branch_id, r.employee_id)
    and (r.user_id is null or (r.membership_id is not null and exists (
      select 1 from core.memberships as m where (m.tenant_id, m.id, m.user_id) = (r.tenant_id, r.membership_id, r.user_id)
        and m.status = 'active'
    ) and (r.app <> 'employee' or exists (
      select 1 from people_private.account_links as l
      where (l.tenant_id, l.id, l.user_id, l.employee_id, l.legal_entity_id, l.branch_id) =
        (r.tenant_id, r.link_id, r.user_id, r.employee_id, r.approved_legal_entity_id, r.approved_branch_id)
        and l.status = 'accepted'
    ))));
$$;

create function mobile_enrollment.projection(r mobile_enrollment.requests)
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'request_id', r.id, 'tenant_id', r.tenant_id, 'app', r.app, 'status', r.status,
    'display_name', r.display_name, 'employee_number', r.employee_number, 'mobile_number', r.mobile_number,
    'legal_entity_id', r.legal_entity_id, 'branch_id', r.branch_id,
    'branch_name', (select b.name from core.branches as b where (b.tenant_id, b.id) = (r.tenant_id, r.branch_id)),
    'device_info', r.device_info, 'submissions', r.submissions, 'submitted_at', r.submitted_at,
    'has_photo', r.photo_path is not null, 'review_note', r.review_note,
    'employee_id', r.employee_id,
    'employee_name', (select e.display_name from people.employees as e
      where (e.tenant_id, e.legal_entity_id, e.id) = (r.tenant_id, r.approved_legal_entity_id, r.employee_id)),
    'approved_legal_entity_id', r.approved_legal_entity_id, 'approved_branch_id', r.approved_branch_id,
    'decided_at', r.decided_at, 'revoked_reason', r.revoked_reason, 'revoked_at', r.revoked_at,
    'signed_in', r.user_id is not null, 'last_sign_in_at', r.last_sign_in_at, 'version', r.version
  );
$$;

-- Ends an approved phone's identity: membership and HR link revoked,
-- sessions and open challenges removed.
create function mobile_enrollment.end_identity(r mobile_enrollment.requests, p_actor uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if r.membership_id is not null then
    update core.memberships set status = 'revoked', version = version + 1, updated_at = statement_timestamp()
      where tenant_id = r.tenant_id and id = r.membership_id and status <> 'revoked';
  end if;
  if r.link_id is not null then
    update people_private.account_links set status = 'revoked', version = version + 1
      where tenant_id = r.tenant_id and id = r.link_id and status = 'accepted';
    if found then
      insert into people_private.link_events (tenant_id, legal_entity_id, employee_id, link_id, event_type,
        recorded_by, actor_kind)
      values (r.tenant_id, r.approved_legal_entity_id, r.employee_id, r.link_id, 'link_revoke', p_actor, 'user');
    end if;
  end if;
  if r.user_id is not null then
    delete from auth.sessions where user_id = r.user_id;
  end if;
  delete from mobile_enrollment.challenges where request_id = r.id;
end;
$$;

create function mobile_enrollment.require_ticket(p_ticket_hash text, p_app text)
returns mobile_enrollment.tickets language plpgsql stable security definer set search_path = '' as $$
declare t mobile_enrollment.tickets;
begin
  select k.* into t from mobile_enrollment.tickets as k
  join mobile_enrollment.logins as l on (l.tenant_id, l.app, l.generation) = (k.tenant_id, k.app, k.generation)
  where k.ticket_hash = p_ticket_hash and k.app = p_app and k.expires_at > clock_timestamp();
  if not found or not mobile_enrollment.available(t.tenant_id, t.app) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_TICKET_INVALID';
  end if;
  return t;
end;
$$;

-- Company administration guards every new membership. An enrollment identity
-- is bound by the service function below, which authorizes it from the
-- approved request instead. Same approach as
-- 20261106106000_managed_login_membership_bridge.sql.
create function core.mobile_enrollment_membership_binding(p_tenant_id uuid, p_user_id uuid)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from mobile_enrollment.requests as r
    where r.tenant_id = p_tenant_id and r.user_id = p_user_id and r.status = 'approved' and r.membership_id is null
  );
$$;
revoke all on function core.mobile_enrollment_membership_binding(uuid, uuid) from public, anon;
grant execute on function core.mobile_enrollment_membership_binding(uuid, uuid) to authenticated, service_role;

do $bridge$
begin
  if exists (select 1 from pg_trigger where tgname = 'workspace_admin_membership_insert_guard'
      and tgrelid = 'core.memberships'::regclass) then
    drop trigger workspace_admin_membership_insert_guard on core.memberships;
    create trigger workspace_admin_membership_insert_guard before insert on core.memberships
      for each row when (not (core.organization_membership_is_managed(new.tenant_id, new.user_id)
        or core.mobile_enrollment_membership_binding(new.tenant_id, new.user_id)))
      execute function workspace_admin.guard_membership_activation();
  end if;
end;
$bridge$;

-- Employee app identities pass People's self-service gate for their own
-- record only, like a managed Employee App login does.
create function mobile_enrollment.require_employee_access(p_tenant_id uuid, p_entity_id uuid,
  p_branch_id uuid, p_permission text)
returns void language plpgsql stable security definer set search_path = '' as $$
declare r mobile_enrollment.requests;
begin
  select * into r from mobile_enrollment.requests where user_id = auth.uid() and app = 'employee';
  if not found or p_permission is null or p_permission <> all (people_private.employee_self_permissions())
      or (r.tenant_id, r.approved_legal_entity_id, r.approved_branch_id) is distinct from (p_tenant_id, p_entity_id, p_branch_id)
      or r.membership_id is null or not mobile_enrollment.device_ready(r)
      or not core.has_permission(p_tenant_id, p_permission, p_entity_id, p_branch_id) then
    raise exception using errcode = '42501', message = 'EMPLOYEE_SELF_SCOPE_DENIED';
  end if;
end;
$$;

do $patch$
declare
  v_function regprocedure := to_regprocedure('people.require_access(uuid,uuid,uuid,text)');
  v_definition text;
  v_marker text := 'select * into s from people_private.managed_staff_identities where user_id = auth.uid() and kind = ''employee'';';
begin
  v_definition := pg_get_functiondef(v_function);
  if length(v_definition) - length(replace(v_definition, v_marker, '')) <> length(v_marker) then
    raise exception 'Unreviewed People access helper';
  end if;
  execute replace(v_definition, v_marker,
    'if exists (select 1 from mobile_enrollment.requests where user_id = auth.uid() and app = ''employee'') then
    perform mobile_enrollment.require_employee_access(p_tenant_id, p_entity_id, p_branch_id, p_permission);
    return;
  end if;
  ' || v_marker);
end;
$patch$;

-- Shared login (staff) ------------------------------------------------------

create function api.mobile_enrollment_set_login(p_tenant_id uuid, p_app text, p_username text, p_password text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_login mobile_enrollment.logins; v_username text := lower(btrim(p_username));
begin
  perform mobile_enrollment.require_staff(p_tenant_id, p_app, 'manage', null, null);
  if v_username is null or v_username !~ '^[a-z0-9][a-z0-9._-]{3,47}$' then
    raise exception using errcode = '22023', message = 'ENROLLMENT_USERNAME_INVALID';
  end if;
  if p_password is null or char_length(p_password) < 10 or octet_length(p_password) > 72
      or p_password ~ '[[:cntrl:]]' or position(v_username in lower(p_password)) > 0 then
    raise exception using errcode = '22023', message = 'ENROLLMENT_PASSWORD_WEAK';
  end if;
  if exists (select 1 from mobile_enrollment.logins as l
      where l.app = p_app and l.username = v_username and l.tenant_id <> p_tenant_id) then
    raise exception using errcode = '23505', message = 'ENROLLMENT_USERNAME_TAKEN';
  end if;
  insert into mobile_enrollment.logins as l (tenant_id, app, username, password_hash, rotated_by)
  values (p_tenant_id, p_app, v_username, extensions.crypt(p_password, extensions.gen_salt('bf', 10)), auth.uid())
  on conflict (tenant_id, app) do update set username = excluded.username, password_hash = excluded.password_hash,
    generation = gen_random_uuid(), failed_attempts = 0, locked_until = null, rotated_by = excluded.rotated_by,
    rotated_at = statement_timestamp(), version = l.version + 1
  returning * into v_login;
  delete from mobile_enrollment.tickets where tenant_id = p_tenant_id and app = p_app;
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id, metadata)
  values (p_tenant_id, auth.uid(), gen_random_uuid(),
    case when v_login.version = 1 then 'mobile_enrollment.login_set' else 'mobile_enrollment.login_rotated' end,
    'mobile_enrollment_login', p_tenant_id, jsonb_build_object('app', p_app, 'username', v_username));
  return jsonb_build_object('app', p_app, 'username', v_login.username, 'rotated_at', v_login.rotated_at,
    'version', v_login.version);
end;
$$;

create function api.mobile_enrollment_login_status(p_tenant_id uuid, p_app text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_login mobile_enrollment.logins;
begin
  perform mobile_enrollment.require_staff(p_tenant_id, p_app, 'manage', null, null);
  select * into v_login from mobile_enrollment.logins where tenant_id = p_tenant_id and app = p_app;
  if not found then return jsonb_build_object('app', p_app, 'configured', false); end if;
  return jsonb_build_object('app', p_app, 'configured', true, 'username', v_login.username,
    'rotated_at', v_login.rotated_at, 'version', v_login.version,
    'locked_until', case when v_login.locked_until > clock_timestamp() then v_login.locked_until end);
end;
$$;

-- Shared login and submission (edge function, service role) -----------------

-- Returns a result instead of raising, so the failure count is kept.
create function api.mobile_enrollment_verify_login(p_app text, p_username text, p_password text, p_ticket_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_login mobile_enrollment.logins; v_now timestamptz := clock_timestamp(); v_locked boolean;
begin
  if p_ticket_hash is null or p_ticket_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'ENROLLMENT_TICKET_INVALID';
  end if;
  select * into v_login from mobile_enrollment.logins
    where app = p_app and username = lower(btrim(p_username)) for update;
  if not found then
    -- Same work as a wrong password, so unknown usernames are not revealed by timing.
    perform extensions.crypt(coalesce(p_password, ''), '$2a$10$zpPcKV18dMAqL9tgX0pxpeaR0zZuIizqZS7LFF571v2farKIlcI.a');
    return jsonb_build_object('result', 'invalid');
  end if;
  if v_login.locked_until > v_now then
    return jsonb_build_object('result', 'locked', 'locked_until', v_login.locked_until);
  end if;
  if p_password is null or octet_length(p_password) > 72
      or extensions.crypt(p_password, v_login.password_hash) <> v_login.password_hash then
    v_locked := v_login.failed_attempts + 1 >= 5;
    update mobile_enrollment.logins set
      failed_attempts = case when v_locked then 0 else failed_attempts + 1 end,
      locked_until = case when v_locked then v_now + interval '15 minutes' else locked_until end
    where tenant_id = v_login.tenant_id and app = v_login.app
    returning * into v_login;
    insert into mobile_enrollment.events (tenant_id, app, event_type, detail)
    values (v_login.tenant_id, v_login.app, case when v_locked then 'login_locked' else 'login_failed' end,
      jsonb_build_object('generation', v_login.generation));
    return case when v_locked then jsonb_build_object('result', 'locked', 'locked_until', v_login.locked_until)
      else jsonb_build_object('result', 'invalid') end;
  end if;
  if not mobile_enrollment.available(v_login.tenant_id, v_login.app) then
    return jsonb_build_object('result', 'unavailable');
  end if;
  update mobile_enrollment.logins set failed_attempts = 0
    where tenant_id = v_login.tenant_id and app = v_login.app and failed_attempts <> 0;
  delete from mobile_enrollment.tickets where tenant_id = v_login.tenant_id and app = v_login.app and expires_at <= v_now;
  insert into mobile_enrollment.tickets (ticket_hash, tenant_id, app, generation, expires_at)
  values (p_ticket_hash, v_login.tenant_id, v_login.app, v_login.generation, v_now + interval '30 minutes');
  insert into mobile_enrollment.events (tenant_id, app, event_type, detail)
  values (v_login.tenant_id, v_login.app, 'login_verified', jsonb_build_object('generation', v_login.generation));
  return jsonb_build_object('result', 'ok', 'app', v_login.app, 'tenant_id', v_login.tenant_id,
    'organization', (select t.name from core.tenants as t where t.id = v_login.tenant_id),
    'expires_at', v_now + interval '30 minutes',
    'branches', (select coalesce(jsonb_agg(jsonb_build_object('branch_id', b.id, 'branch_name', b.name,
        'legal_entity_id', e.id, 'company_name', e.name) order by e.name, b.name, b.id), '[]')
      from core.branches as b join core.legal_entities as e on (e.tenant_id, e.id) = (b.tenant_id, b.legal_entity_id)
      where b.tenant_id = v_login.tenant_id and b.status = 'active' and e.status = 'active'));
end;
$$;

create function api.mobile_enrollment_check_ticket(p_ticket_hash text, p_app text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t mobile_enrollment.tickets;
begin
  t := mobile_enrollment.require_ticket(p_ticket_hash, p_app);
  return jsonb_build_object('tenant_id', t.tenant_id, 'app', t.app, 'expires_at', t.expires_at);
end;
$$;

create function api.mobile_enrollment_submit(p_ticket_hash text, p_app text, p_client_submission_id uuid,
  p_branch_id uuid, p_display_name text, p_photo_path text, p_employee_number text, p_mobile_number text,
  p_device_public_key text, p_device_info jsonb, p_secret_hash text)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  t mobile_enrollment.tickets;
  r mobile_enrollment.requests;
  v_entity uuid;
  v_fingerprint text;
  v_name text := btrim(p_display_name);
  v_employee_number text := nullif(btrim(p_employee_number), '');
  v_mobile text := nullif(regexp_replace(coalesce(p_mobile_number, ''), '[ -]', '', 'g'), '');
  v_info jsonb := coalesce(p_device_info, '{}');
  v_previous text;
  v_replay boolean := false;
  v_event text;
  v_now timestamptz := clock_timestamp();
begin
  t := mobile_enrollment.require_ticket(p_ticket_hash, p_app);
  select b.legal_entity_id into v_entity from core.branches as b
  join core.legal_entities as e on (e.tenant_id, e.id) = (b.tenant_id, b.legal_entity_id)
  where b.tenant_id = t.tenant_id and b.id = p_branch_id and b.status = 'active' and e.status = 'active';
  if v_entity is null then raise exception using errcode = '22023', message = 'ENROLLMENT_BRANCH_INVALID'; end if;
  if p_device_public_key is null or char_length(p_device_public_key) not between 40 and 400
      or p_device_public_key !~ '^[A-Za-z0-9+/]+={0,2}$' then
    raise exception using errcode = '22023', message = 'ENROLLMENT_DEVICE_KEY_INVALID';
  end if;
  begin
    v_fingerprint := encode(extensions.digest(decode(p_device_public_key, 'base64'), 'sha256'), 'hex');
  exception when others then
    raise exception using errcode = '22023', message = 'ENROLLMENT_DEVICE_KEY_INVALID';
  end;
  if p_client_submission_id is null
      or p_photo_path is distinct from p_app || '/' || v_fingerprint || '/' || p_client_submission_id || '.jpg' then
    raise exception using errcode = '22023', message = 'ENROLLMENT_PHOTO_INVALID';
  end if;
  if p_secret_hash is null or p_secret_hash !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'ENROLLMENT_SECRET_INVALID';
  end if;
  if v_name is null or char_length(v_name) not between 1 and 80 or v_name ~ '[[:cntrl:]]'
      or (v_employee_number is not null and v_employee_number !~ '^[A-Za-z0-9_-]{1,32}$')
      or (v_mobile is not null and v_mobile !~ '^\+?[0-9]{7,15}$')
      or jsonb_typeof(v_info) <> 'object'
      or exists (select 1 from jsonb_each(v_info) as x(k, v) where k not in ('model', 'os', 'os_version', 'app_version', 'locale')
        or jsonb_typeof(v) <> 'string' or char_length(v #>> '{}') > 64 or (v #>> '{}') ~ '[[:cntrl:]]') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_FIELDS_INVALID';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(t.tenant_id::text || p_app || v_fingerprint, 71231));
  select * into r from mobile_enrollment.requests
    where tenant_id = t.tenant_id and app = p_app and device_fingerprint = v_fingerprint
      and status in ('pending', 'returned', 'approved') for update;
  if found and r.status = 'approved' then
    raise exception using errcode = '55000', message = 'ENROLLMENT_DEVICE_APPROVED';
  end if;
  if found then
    v_replay := r.status = 'pending' and r.client_submission_id = p_client_submission_id;
    v_event := case when v_replay then 'submission_replayed' when r.status = 'returned' then 'resubmitted'
      else 'submission_updated' end;
    v_previous := r.photo_path;
    update mobile_enrollment.requests set legal_entity_id = v_entity, branch_id = p_branch_id,
      display_name = v_name, photo_path = p_photo_path, employee_number = v_employee_number,
      mobile_number = v_mobile, device_info = v_info, secret_hash = p_secret_hash,
      client_submission_id = p_client_submission_id, status = 'pending',
      submissions = submissions + case when v_replay then 0 else 1 end,
      submitted_at = case when v_replay then submitted_at else v_now end,
      updated_at = v_now, version = version + 1
    where id = r.id returning * into r;
    if v_previous is not null and v_previous <> r.photo_path then
      insert into mobile_enrollment.photo_purge_queue (path, tenant_id, due_at)
      values (v_previous, r.tenant_id, v_now) on conflict (path) do nothing;
    end if;
  else
    v_event := 'submitted';
    insert into mobile_enrollment.requests (tenant_id, app, legal_entity_id, branch_id, display_name, photo_path,
      employee_number, mobile_number, device_public_key, device_fingerprint, device_info, secret_hash,
      client_submission_id, submitted_at, created_at, updated_at)
    values (t.tenant_id, p_app, v_entity, p_branch_id, v_name, p_photo_path, v_employee_number, v_mobile,
      p_device_public_key, v_fingerprint, v_info, p_secret_hash, p_client_submission_id, v_now, v_now, v_now)
    returning * into r;
  end if;
  perform mobile_enrollment.record(r, v_event, null, jsonb_build_object('submission_id', p_client_submission_id));
  return jsonb_build_object('request_id', r.id, 'status', r.status, 'replay', v_replay, 'submissions', r.submissions);
end;
$$;

-- The phone reads only its own request, with the secret the server returned.
create function api.mobile_enrollment_status(p_request_id uuid, p_secret_hash text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r mobile_enrollment.requests;
begin
  select * into r from mobile_enrollment.requests where id = p_request_id;
  if not found or p_secret_hash is null or r.secret_hash <> p_secret_hash then
    raise exception using errcode = '42501', message = 'ENROLLMENT_REQUEST_NOT_FOUND';
  end if;
  return jsonb_build_object('request_id', r.id, 'app', r.app, 'status', r.status, 'display_name', r.display_name,
    'branch_name', (select b.name from core.branches as b
      where (b.tenant_id, b.id) = (r.tenant_id, coalesce(r.approved_branch_id, r.branch_id))),
    'submitted_at', r.submitted_at, 'decided_at', r.decided_at,
    'note', case when r.status in ('returned', 'rejected') then r.review_note end,
    'sign_in_ready', mobile_enrollment.device_ready(r));
end;
$$;

-- Review (staff) -------------------------------------------------------------

create function api.mobile_enrollment_queue(p_tenant_id uuid, p_app text, p_status text default 'pending')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  if p_status is null or p_status not in ('pending', 'returned', 'approved', 'rejected', 'revoked') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_STATUS_INVALID';
  end if;
  -- Any review grant opens the queue; each row is then filtered by its branch.
  perform mobile_enrollment.require_staff(p_tenant_id, p_app, 'review', null, null, true);
  return (select coalesce(jsonb_agg(mobile_enrollment.projection(q) order by q.submitted_at, q.id), '[]')
    from (select r.* from mobile_enrollment.requests as r
      where r.tenant_id = p_tenant_id and r.app = p_app and r.status = p_status
        and core.has_permission(p_tenant_id, mobile_enrollment.permission(p_app, 'review'),
          coalesce(r.approved_legal_entity_id, r.legal_entity_id), coalesce(r.approved_branch_id, r.branch_id))
      order by r.submitted_at, r.id limit 200) as q);
end;
$$;

-- The edge function turns the returned path into a short-lived signed URL.
create function api.mobile_enrollment_photo(p_request_id uuid)
returns text language plpgsql security definer set search_path = '' as $$
declare r mobile_enrollment.requests;
begin
  select * into r from mobile_enrollment.requests where id = p_request_id;
  if not found then raise exception using errcode = '42501', message = 'ENROLLMENT_FORBIDDEN'; end if;
  perform mobile_enrollment.require_staff(r.tenant_id, r.app, 'review',
    coalesce(r.approved_legal_entity_id, r.legal_entity_id), coalesce(r.approved_branch_id, r.branch_id));
  if r.photo_path is null then
    raise exception using errcode = 'P0002', message = 'ENROLLMENT_PHOTO_UNAVAILABLE';
  end if;
  perform mobile_enrollment.record(r, 'photo_viewed', auth.uid());
  return r.photo_path;
end;
$$;

create function api.mobile_enrollment_decide(p_request_id uuid, p_decision text, p_expected_version bigint,
  p_note text default null, p_employee_id uuid default null, p_branch_id uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r mobile_enrollment.requests;
  v_note text := nullif(btrim(p_note), '');
  v_branch uuid;
  v_entity uuid;
  v_now timestamptz := clock_timestamp();
begin
  select * into r from mobile_enrollment.requests where id = p_request_id for update;
  if not found then raise exception using errcode = '42501', message = 'ENROLLMENT_FORBIDDEN'; end if;
  perform mobile_enrollment.require_staff(r.tenant_id, r.app, 'review', r.legal_entity_id, r.branch_id);
  if p_expected_version is distinct from r.version then
    raise exception using errcode = '40001', message = 'ENROLLMENT_VERSION_CONFLICT';
  end if;
  if r.status <> 'pending' then raise exception using errcode = '55000', message = 'ENROLLMENT_NOT_PENDING'; end if;
  if v_note is not null and (char_length(v_note) > 500 or v_note ~ '[\x01-\x09\x0b-\x1f\x7f]') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_NOTE_INVALID';
  end if;

  if p_decision in ('return', 'reject') then
    if v_note is null then raise exception using errcode = '22023', message = 'ENROLLMENT_NOTE_REQUIRED'; end if;
    update mobile_enrollment.requests set status = case p_decision when 'return' then 'returned' else 'rejected' end,
      review_note = v_note, decided_by = auth.uid(), decided_at = v_now, updated_at = v_now, version = version + 1
    where id = r.id returning * into r;
  elsif p_decision = 'approve' then
    v_branch := coalesce(p_branch_id, r.branch_id);
    select b.legal_entity_id into v_entity from core.branches as b
      where b.tenant_id = r.tenant_id and b.id = v_branch and b.status = 'active';
    if v_entity is null then raise exception using errcode = '22023', message = 'ENROLLMENT_BRANCH_INVALID'; end if;
    if v_branch <> r.branch_id then
      perform mobile_enrollment.require_staff(r.tenant_id, r.app, 'review', v_entity, v_branch);
    end if;
    if p_employee_id is null
        or not people_private.managed_employee_is_current(r.tenant_id, v_entity, v_branch, p_employee_id) then
      raise exception using errcode = '22023', message = 'ENROLLMENT_EMPLOYEE_NOT_CURRENT';
    end if;
    if exists (select 1 from people_private.account_links as l where l.tenant_id = r.tenant_id
        and l.employee_id = p_employee_id and l.user_id = auth.uid() and l.status = 'accepted') then
      raise exception using errcode = '42501', message = 'ENROLLMENT_SELF_APPROVAL_DENIED';
    end if;
    if exists (select 1 from mobile_enrollment.requests as o where o.tenant_id = r.tenant_id and o.app = r.app
        and o.employee_id = p_employee_id and o.status = 'approved') then
      raise exception using errcode = '23505', message = 'ENROLLMENT_PERSON_HAS_PHONE';
    end if;
    if r.app = 'employee' and exists (select 1 from people_private.account_links as l
        where l.tenant_id = r.tenant_id and l.employee_id = p_employee_id and l.status in ('pending', 'accepted')) then
      raise exception using errcode = '23505', message = 'ENROLLMENT_EMPLOYEE_ALREADY_LINKED';
    end if;
    perform mobile_enrollment.require_seat(r.tenant_id);
    update mobile_enrollment.requests set status = 'approved', employee_id = p_employee_id,
      approved_legal_entity_id = v_entity, approved_branch_id = v_branch, review_note = v_note,
      decided_by = auth.uid(), decided_at = v_now, updated_at = v_now, version = version + 1
    where id = r.id returning * into r;
  else
    raise exception using errcode = '22023', message = 'ENROLLMENT_DECISION_INVALID';
  end if;

  perform mobile_enrollment.record(r, 'request_' || r.status, auth.uid());
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, metadata)
  values (r.tenant_id, auth.uid(), gen_random_uuid(), 'mobile_enrollment.request_' || r.status,
    'mobile_enrollment_request', r.id, coalesce(r.approved_legal_entity_id, r.legal_entity_id),
    coalesce(r.approved_branch_id, r.branch_id), jsonb_build_object('app', r.app, 'employee_id', r.employee_id));
  return mobile_enrollment.projection(r);
end;
$$;

-- One action for a phone change, branch change, exit or rejection.
create function api.mobile_enrollment_revoke(p_request_id uuid, p_reason text, p_expected_version bigint,
  p_note text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r mobile_enrollment.requests; v_note text := nullif(btrim(p_note), ''); v_now timestamptz := clock_timestamp();
begin
  select * into r from mobile_enrollment.requests where id = p_request_id for update;
  if not found or r.status not in ('approved', 'revoked') then
    raise exception using errcode = '42501', message = 'ENROLLMENT_FORBIDDEN';
  end if;
  perform mobile_enrollment.require_staff(r.tenant_id, r.app, 'review', r.approved_legal_entity_id, r.approved_branch_id);
  if p_expected_version is distinct from r.version then
    raise exception using errcode = '40001', message = 'ENROLLMENT_VERSION_CONFLICT';
  end if;
  if r.status <> 'approved' then raise exception using errcode = '55000', message = 'ENROLLMENT_NOT_APPROVED'; end if;
  if p_reason is null or p_reason not in ('phone_change', 'branch_change', 'exit', 'rejection', 'other') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_REASON_INVALID';
  end if;
  if v_note is not null and (char_length(v_note) > 500 or v_note ~ '[\x01-\x09\x0b-\x1f\x7f]') then
    raise exception using errcode = '22023', message = 'ENROLLMENT_NOTE_INVALID';
  end if;
  perform mobile_enrollment.end_identity(r, auth.uid());
  update mobile_enrollment.requests set status = 'revoked', revoked_reason = p_reason, revoked_by = auth.uid(),
    revoked_at = v_now, review_note = coalesce(v_note, review_note), updated_at = v_now, version = version + 1
  where id = r.id returning * into r;
  perform mobile_enrollment.record(r, 'device_revoked', auth.uid(), jsonb_build_object('reason', p_reason));
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, metadata)
  values (r.tenant_id, auth.uid(), gen_random_uuid(), 'mobile_enrollment.device_revoked', 'mobile_enrollment_request',
    r.id, r.approved_legal_entity_id, r.approved_branch_id, jsonb_build_object('app', r.app, 'reason', p_reason));
  return mobile_enrollment.projection(r);
end;
$$;

-- Signed-challenge sign-in (edge function, service role) ---------------------

create function api.mobile_enrollment_begin_sign_in(p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r mobile_enrollment.requests; v_challenge mobile_enrollment.challenges; v_now timestamptz := clock_timestamp();
begin
  select * into r from mobile_enrollment.requests where id = p_request_id for update;
  if not found or not mobile_enrollment.device_ready(r) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SIGN_IN_UNAVAILABLE';
  end if;
  delete from mobile_enrollment.challenges where request_id = r.id and (used_at is not null or expires_at <= v_now);
  if (select count(*) from mobile_enrollment.challenges where request_id = r.id) >= 5 then
    raise exception using errcode = '54000', message = 'ENROLLMENT_SIGN_IN_LIMITED';
  end if;
  insert into mobile_enrollment.challenges (request_id, nonce, expires_at)
  values (r.id, encode(extensions.gen_random_bytes(32), 'hex'), v_now + interval '2 minutes')
  returning * into v_challenge;
  return jsonb_build_object('challenge_id', v_challenge.id, 'nonce', v_challenge.nonce,
    'expires_at', v_challenge.expires_at);
end;
$$;

create function api.mobile_enrollment_challenge(p_challenge_id uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c mobile_enrollment.challenges; r mobile_enrollment.requests;
begin
  select * into c from mobile_enrollment.challenges
    where id = p_challenge_id and used_at is null and expires_at > clock_timestamp();
  if not found then raise exception using errcode = '42501', message = 'ENROLLMENT_CHALLENGE_INVALID'; end if;
  select * into strict r from mobile_enrollment.requests where id = c.request_id;
  return jsonb_build_object('challenge_id', c.id, 'request_id', r.id, 'nonce', c.nonce,
    'public_key', r.device_public_key);
end;
$$;

create function api.mobile_enrollment_discard_challenge(p_challenge_id uuid)
returns void language sql security definer set search_path = '' as $$
  delete from mobile_enrollment.challenges where id = p_challenge_id;
$$;

-- Consumes the challenge after the edge function verified its signature.
create function api.mobile_enrollment_complete_sign_in(p_challenge_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v_request uuid; r mobile_enrollment.requests;
begin
  update mobile_enrollment.challenges set used_at = clock_timestamp()
    where id = p_challenge_id and used_at is null and expires_at > clock_timestamp()
    returning request_id into v_request;
  if v_request is null then raise exception using errcode = '42501', message = 'ENROLLMENT_CHALLENGE_INVALID'; end if;
  select * into strict r from mobile_enrollment.requests where id = v_request for update;
  if not mobile_enrollment.device_ready(r) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SIGN_IN_UNAVAILABLE';
  end if;
  return jsonb_build_object('request_id', r.id, 'tenant_id', r.tenant_id, 'app', r.app,
    'user_id', r.user_id, 'email', mobile_enrollment.alias(r.id));
end;
$$;

-- Binds the passwordless Auth user the edge function created for an approved
-- phone. Returns the identity already bound when another call won the race.
create function api.mobile_enrollment_bind_identity(p_request_id uuid, p_user_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  r mobile_enrollment.requests;
  v_role_code text;
  v_role_id uuid;
  v_permissions text[];
  v_membership uuid;
  v_link uuid;
  v_now timestamptz := clock_timestamp();
begin
  select * into r from mobile_enrollment.requests where id = p_request_id for update;
  if not found or not mobile_enrollment.device_ready(r) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SIGN_IN_UNAVAILABLE';
  end if;
  if r.user_id is not null then
    return jsonb_build_object('user_id', r.user_id, 'membership_id', r.membership_id, 'created', false);
  end if;
  if not exists (select 1 from auth.users as u where u.id = p_user_id and u.email = mobile_enrollment.alias(r.id)
        and u.deleted_at is null and coalesce(u.encrypted_password, '') = ''
        and u.raw_app_meta_data->>'mobile_enrollment_request_id' = r.id::text
        and u.raw_app_meta_data->>'provisioned_tenant_id' = r.tenant_id::text)
      or exists (select 1 from core.memberships as m where m.user_id = p_user_id) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_IDENTITY_INVALID';
  end if;
  perform mobile_enrollment.require_seat(r.tenant_id);

  if r.app = 'employee' then
    v_role_code := 'people.employee_app';
    v_permissions := people_private.employee_self_permissions();
  else
    v_role_code := 'field_sales.rep';
    v_permissions := array['sales.field.customers.view', 'sales.field.catalogue.view',
      'sales.field.orders.submit', 'sales.field.visits.record'];
  end if;
  insert into core.roles (tenant_id, code, name, is_system, requires_mfa)
  values (r.tenant_id, v_role_code, case r.app when 'employee' then 'Employee App' else 'Field rep' end, true, false)
  on conflict (tenant_id, code) do nothing;
  select id into v_role_id from core.roles
    where tenant_id = r.tenant_id and code = v_role_code and is_system and not requires_mfa;
  if v_role_id is null or exists (select 1 from core.role_permissions as rp
      where rp.role_id = v_role_id and rp.permission_code <> all (v_permissions)) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_ROLE_INVALID';
  end if;
  insert into core.role_permissions (tenant_id, role_id, permission_code)
    select r.tenant_id, v_role_id, p.code from core.permissions as p where p.code = any (v_permissions)
    on conflict do nothing;

  update mobile_enrollment.requests set user_id = p_user_id where id = r.id;
  insert into core.memberships (tenant_id, user_id, invited_by, joined_at)
    values (r.tenant_id, p_user_id, r.decided_by, v_now) returning id into v_membership;
  insert into core.role_assignments (tenant_id, membership_id, role_id, legal_entity_id, branch_id, created_by)
    values (r.tenant_id, v_membership, v_role_id, r.approved_legal_entity_id, r.approved_branch_id, r.decided_by);
  if r.app = 'employee' then
    v_link := gen_random_uuid();
    insert into people_private.account_links (id, tenant_id, legal_entity_id, branch_id, employee_id, membership_id,
      user_id, status, initiated_by, accepted_at)
    values (v_link, r.tenant_id, r.approved_legal_entity_id, r.approved_branch_id, r.employee_id, v_membership,
      p_user_id, 'accepted', r.decided_by, v_now);
    insert into people_private.link_events (tenant_id, legal_entity_id, employee_id, link_id, event_type,
      recorded_by, actor_kind)
    values (r.tenant_id, r.approved_legal_entity_id, r.employee_id, v_link, 'link_accept', p_user_id, 'user');
  else
    insert into field_sales.principals (tenant_id, user_id) values (r.tenant_id, p_user_id) on conflict do nothing;
  end if;
  update mobile_enrollment.requests set membership_id = v_membership, link_id = v_link, updated_at = v_now,
    version = version + 1
  where id = r.id returning * into r;
  perform mobile_enrollment.record(r, 'identity_bound', p_user_id);
  insert into audit.events (tenant_id, actor_id, request_id, event_type, aggregate_type, aggregate_id,
    legal_entity_id, branch_id, metadata)
  values (r.tenant_id, p_user_id, gen_random_uuid(), 'mobile_enrollment.identity_bound', 'mobile_enrollment_request',
    r.id, r.approved_legal_entity_id, r.approved_branch_id, jsonb_build_object('app', r.app));
  return jsonb_build_object('user_id', p_user_id, 'membership_id', v_membership, 'created', true);
end;
$$;

-- Bounds the new session to 12 hours; the phone signs in again with its key.
create function api.mobile_enrollment_bound_session(p_request_id uuid, p_user_id uuid, p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r mobile_enrollment.requests; v_not_after timestamptz := clock_timestamp() + interval '12 hours';
begin
  select * into r from mobile_enrollment.requests where id = p_request_id for update;
  if not found or r.user_id is distinct from p_user_id or not mobile_enrollment.device_ready(r) then
    raise exception using errcode = '42501', message = 'ENROLLMENT_SIGN_IN_UNAVAILABLE';
  end if;
  update auth.sessions set not_after = least(coalesce(not_after, v_not_after), v_not_after)
    where id = p_session_id and user_id = p_user_id;
  if not found then raise exception using errcode = '42501', message = 'ENROLLMENT_SIGN_IN_UNAVAILABLE'; end if;
  update mobile_enrollment.requests set last_sign_in_at = clock_timestamp() where id = r.id;
  perform mobile_enrollment.record(r, 'signed_in', p_user_id);
  return jsonb_build_object('not_after', v_not_after);
end;
$$;

-- Photo retention (edge function, service role) ------------------------------

create function api.mobile_enrollment_purge_claim(p_limit integer default 50)
returns jsonb language sql stable security definer set search_path = '' as $$
  select coalesce(jsonb_agg(x.path order by x.path), '[]') from (
    select r.photo_path as path from mobile_enrollment.requests as r
      where r.status in ('returned', 'rejected') and r.photo_path is not null
        and r.decided_at <= clock_timestamp() - interval '30 days'
    union
    select q.path from mobile_enrollment.photo_purge_queue as q where q.due_at <= clock_timestamp()
    order by 1 limit least(greatest(coalesce(p_limit, 50), 1), 100)
  ) as x;
$$;

-- Called after the objects are deleted from the bucket.
create function api.mobile_enrollment_purge_complete(p_paths text[])
returns integer language plpgsql security definer set search_path = '' as $$
declare v_requests integer; v_queue integer;
begin
  update mobile_enrollment.requests set photo_path = null, photo_deleted_at = clock_timestamp()
    where photo_path = any (p_paths) and status in ('returned', 'rejected')
      and decided_at <= clock_timestamp() - interval '30 days';
  get diagnostics v_requests = row_count;
  delete from mobile_enrollment.photo_purge_queue where path = any (p_paths) and due_at <= clock_timestamp();
  get diagnostics v_queue = row_count;
  return v_requests + v_queue;
end;
$$;

-- Grants -------------------------------------------------------------------

revoke all on all functions in schema mobile_enrollment from public, anon, authenticated, service_role;
revoke all on function
  api.mobile_enrollment_set_login(uuid, text, text, text), api.mobile_enrollment_login_status(uuid, text),
  api.mobile_enrollment_verify_login(text, text, text, text), api.mobile_enrollment_check_ticket(text, text),
  api.mobile_enrollment_submit(text, text, uuid, uuid, text, text, text, text, text, jsonb, text),
  api.mobile_enrollment_status(uuid, text), api.mobile_enrollment_queue(uuid, text, text),
  api.mobile_enrollment_photo(uuid), api.mobile_enrollment_decide(uuid, text, bigint, text, uuid, uuid),
  api.mobile_enrollment_revoke(uuid, text, bigint, text), api.mobile_enrollment_begin_sign_in(uuid),
  api.mobile_enrollment_challenge(uuid), api.mobile_enrollment_discard_challenge(uuid),
  api.mobile_enrollment_complete_sign_in(uuid), api.mobile_enrollment_bind_identity(uuid, uuid),
  api.mobile_enrollment_bound_session(uuid, uuid, uuid), api.mobile_enrollment_purge_claim(integer),
  api.mobile_enrollment_purge_complete(text[])
  from public, anon, authenticated, service_role;
grant execute on function
  api.mobile_enrollment_set_login(uuid, text, text, text), api.mobile_enrollment_login_status(uuid, text),
  api.mobile_enrollment_queue(uuid, text, text), api.mobile_enrollment_photo(uuid),
  api.mobile_enrollment_decide(uuid, text, bigint, text, uuid, uuid), api.mobile_enrollment_revoke(uuid, text, bigint, text)
  to authenticated;
grant execute on function
  api.mobile_enrollment_verify_login(text, text, text, text), api.mobile_enrollment_check_ticket(text, text),
  api.mobile_enrollment_submit(text, text, uuid, uuid, text, text, text, text, text, jsonb, text),
  api.mobile_enrollment_status(uuid, text), api.mobile_enrollment_begin_sign_in(uuid),
  api.mobile_enrollment_challenge(uuid), api.mobile_enrollment_discard_challenge(uuid),
  api.mobile_enrollment_complete_sign_in(uuid), api.mobile_enrollment_bind_identity(uuid, uuid),
  api.mobile_enrollment_bound_session(uuid, uuid, uuid), api.mobile_enrollment_purge_claim(integer),
  api.mobile_enrollment_purge_complete(text[])
  to service_role;
