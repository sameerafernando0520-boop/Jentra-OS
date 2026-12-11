// A minimal stand-in for the six pgTAP functions the generated Wave 4
// installed suites use (no_plan, ok, is, throws_ok, lives_ok, finish), so the
// isolated runtime can reuse their fixtures without fetching pgTAP. Every
// result goes to tap_results; a suite reads the failures from there.
export const tapStub = `
create schema if not exists extensions;
create table public.tap_results(n bigserial primary key, ok boolean not null, description text, detail text);
grant insert, select on public.tap_results to public;
grant usage, select on sequence public.tap_results_n_seq to public;
create function extensions.no_plan() returns setof boolean language sql as $$select true$$;
create function extensions.tap_record(p_ok boolean, p_description text, p_detail text default null) returns text
language plpgsql security definer set search_path = '' as $$begin
  insert into public.tap_results(ok, description, detail) values (coalesce(p_ok, false), p_description, p_detail);
  return case when coalesce(p_ok, false) then 'ok' else 'not ok' end || ' - ' || coalesce(p_description, '');
end $$;
create function extensions.ok(p_ok boolean, p_description text default null) returns text
language sql as $$select extensions.tap_record(p_ok, p_description)$$;
create function extensions.is(p_have anyelement, p_want anyelement, p_description text default null) returns text
language sql as $$select extensions.tap_record(p_have is not distinct from p_want, p_description,
  'have ' || coalesce(p_have::text, 'NULL') || ', want ' || coalesce(p_want::text, 'NULL'))$$;
create function extensions.throws_ok(p_sql text, p_code text default null, p_message text default null, p_description text default null)
returns text language plpgsql as $$
declare v_code text; v_message text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_code = returned_sqlstate, v_message = message_text;
    return extensions.tap_record((p_code is null or v_code = p_code) and (p_message is null or v_message = p_message),
      p_description, 'threw ' || v_code || ': ' || v_message);
  end;
  return extensions.tap_record(false, p_description, 'no exception');
end $$;
create function extensions.lives_ok(p_sql text, p_description text default null) returns text language plpgsql as $$
declare v_message text;
begin
  begin
    execute p_sql;
  exception when others then
    get stacked diagnostics v_message = message_text;
    return extensions.tap_record(false, p_description, v_message);
  end;
  return extensions.tap_record(true, p_description);
end $$;
create function extensions.finish(p_exception_on_failure boolean default false) returns setof text language sql as $$select 'finished'::text$$;
grant usage on schema extensions to public;
grant execute on all functions in schema extensions to public;
`;
