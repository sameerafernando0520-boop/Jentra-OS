-- Apply after mobile_enrollment. Staff commands, login rotation and signed
-- photo access stay behind the existing live-session and MFA checks.
create function api.mobile_enrollment_review_page(
  p_tenant_id uuid, p_app text, p_legal_entity_id uuid, p_branch_id uuid,
  p_status text, p_request_id uuid default null,
  p_after_time timestamptz default null, p_after_id uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform mobile_enrollment.require_staff(p_tenant_id,p_app,'review',p_legal_entity_id,p_branch_id);
  if p_legal_entity_id is null or p_branch_id is null or
     p_status is null or p_status not in ('pending','returned','rejected','approved','revoked') or
     (p_after_time is null) <> (p_after_id is null) then
    raise exception using errcode = '22023', message = 'ENROLLMENT_FIELDS_INVALID';
  end if;
  -- Fetch one extra item so the client knows when to offer another page.
  return (select coalesce(jsonb_agg(mobile_enrollment.projection(q) order by q.submitted_at,q.id),'[]')
    from (select r.* from mobile_enrollment.requests r
      where r.tenant_id=p_tenant_id and r.app=p_app and r.status=p_status
        and coalesce(r.approved_legal_entity_id,r.legal_entity_id)=p_legal_entity_id
        and coalesce(r.approved_branch_id,r.branch_id)=p_branch_id
        and (p_request_id is null or r.id=p_request_id)
        and (p_after_time is null or (r.submitted_at,r.id)>(p_after_time,p_after_id))
      order by r.submitted_at,r.id limit 26) q);
end;
$$;

-- A pending request authorizes a minimal roster search at its own branch.
-- Staff choose an exact person. Never trust a phone's supplied employee code.
create function api.mobile_enrollment_roster(p_request_id uuid,p_expected_version bigint,p_search text)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare r mobile_enrollment.requests; v_query text := lower(btrim(p_search));
begin
  select * into r from mobile_enrollment.requests where id=p_request_id;
  if not found then raise exception using errcode='42501', message='ENROLLMENT_FORBIDDEN'; end if;
  perform mobile_enrollment.require_staff(r.tenant_id,r.app,'review',r.legal_entity_id,r.branch_id);
  if r.status <> 'pending' or r.version is distinct from p_expected_version then
    raise exception using errcode='40001', message='ENROLLMENT_VERSION_CONFLICT';
  end if;
  if v_query is null or char_length(v_query) not between 1 and 160 then
    raise exception using errcode='22023', message='ENROLLMENT_FIELDS_INVALID';
  end if;
  return (select coalesce(jsonb_agg(to_jsonb(q) order by q.exact_match desc,q.code),'[]')
    from (select e.id,e.code,e.display_name,lower(e.code)=v_query as exact_match
      from people.employees e
      where e.tenant_id=r.tenant_id and e.legal_entity_id=r.legal_entity_id
        and (position(v_query in lower(e.code))>0 or position(v_query in lower(e.display_name))>0)
        and people_private.managed_employee_is_current(r.tenant_id,r.legal_entity_id,r.branch_id,e.id)
      order by exact_match desc,e.code limit 20) q);
end;
$$;

revoke all on function api.mobile_enrollment_review_page(uuid,text,uuid,uuid,text,uuid,timestamptz,uuid),
  api.mobile_enrollment_roster(uuid,bigint,text) from public,anon,authenticated;
grant execute on function api.mobile_enrollment_review_page(uuid,text,uuid,uuid,text,uuid,timestamptz,uuid),
  api.mobile_enrollment_roster(uuid,bigint,text) to authenticated;
