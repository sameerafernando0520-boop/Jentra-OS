create extension if not exists pgtap with schema extensions;
set local search_path=extensions,public,pg_catalog;
select no_plan();
create function pg_temp.hr(p jsonb,v bigint,k text) returns jsonb language sql as $$
 select api.people_hr_command(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),
 pg_temp.wid(k),pg_temp.wid(k),'2026-09-27T00:00:00Z',p,v)
$$;
create function pg_temp.hp() returns jsonb language sql as $$
 select jsonb_build_object('action','profile_save','id',pg_temp.wid('employee'),'employee_id',pg_temp.wid('employee'),
 'revision_id',pg_temp.wid('private.r1'),'body',jsonb_build_object('personal_email','private-synthetic@jentra.test',
 'personal_phone','synthetic-phone','postal_address','SYNTHETIC_PRIVATE_MARKER','emergency_name','Synthetic Friend'),
 'reason','SYNTHETIC_PRIVATE_REASON')
$$;
create function pg_temp.hl(p text,u text,k text) returns jsonb language sql as $$
 select jsonb_build_object('action','link_initiate','id',pg_temp.wid(k),'employee_id',pg_temp.wid(p),
 'membership_id',pg_temp.wid(u||'.membership'),'user_id',pg_temp.wid(u))
$$;
create function pg_temp.he(k text,kind text,source text,v bigint,revision text) returns jsonb language sql as $$
 select jsonb_build_object('action','export_prepare','id',pg_temp.wid(k),'employee_id',pg_temp.wid('employee'),
 'kind',kind,'source_id',pg_temp.wid(source),'source_version',v,'revision_id',pg_temp.wid(revision))
$$;
create function pg_temp.hreview() returns jsonb language sql as $$
 select jsonb_build_object('action','review_create','id',pg_temp.wid('review'),'employee_id',pg_temp.wid('employee'),
 'reviewer_id',pg_temp.wid('manager'),'revision_id',pg_temp.wid('review.r1'),'start_date',pg_temp.wdate()-5,
 'end_date_exclusive',pg_temp.wdate()+5,'body',jsonb_build_object('objectives',jsonb_build_array('SYNTHETIC_PRIVATE_OBJECTIVE'),
 'comments','SYNTHETIC_PRIVATE_COMMENT'),'reason','Synthetic review fixture')
$$;
create function pg_temp.haction(a text,i text,e text) returns jsonb language sql as $$
 select jsonb_build_object('action',a,'id',pg_temp.wid(i),'employee_id',pg_temp.wid(e))
$$;
create temporary table hr_response(name text primary key,response jsonb);
grant select,insert on hr_response to authenticated,service_role;
-- The two managed staff tables were installed on 18 November without FORCE;
-- 20261201120000_identity_tables_force_rls.sql forces it. Drop this exception
-- once that candidate is installed.
select ok((select bool_and(c.relrowsecurity and (c.relforcerowsecurity
   or c.relname in ('managed_staff_identities','managed_staff_password_grants'))) from pg_class c
 join pg_namespace n on n.oid=c.relnamespace where n.nspname='people_private' and c.relkind='r'),'AC-402 private tables force RLS');
select ok(not has_schema_privilege('authenticated','people_private','USAGE'),'AC-402 private schema denied');
select ok(not has_table_privilege('service_role','people_private.profiles','SELECT'),'AC-402 trusted service only scoped APIs');
select ok(not has_function_privilege('authenticated','api.people_hr_worker_claim(integer)','EXECUTE'),'AC-402 clients cannot purge directly');
select ok(not has_function_privilege('anon','api.people_hr_command(uuid,uuid,uuid,uuid,uuid,timestamptz,jsonb,bigint)','EXECUTE'),'AC-402 anonymous commands denied');
select is((select public::text from storage.buckets where id='jentra-hr-private'),'false','AC-402 separate private bucket');
select ok(exists(select 1 from pg_policies where schemaname='storage' and policyname='wave4_private_hr_no_direct_storage'
 and permissive='RESTRICTIVE'),'AC-402 generic files cannot bypass bucket denial');
select ok(not exists(select 1 from core.role_permissions where tenant_id<>pg_temp.wid('tenant') and permission_code
 in ('people.hr.private.view','people.hr.private.manage','people.hr.documents.view','people.hr.documents.manage',
 'people.reviews.view','people.reviews.manage','people.hr.retention.manage','people.hr.export','people.hr.erase',
 'people.account_links.manage','people.self.view')),'AC-402 no existing role receives private grants');

set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.hp(),0,'profile-before-policy')$$,'55000','HR_CONTENT_EXPIRED','AC-402 no content before policy');
insert into hr_response values('policy',pg_temp.hr(jsonb_build_object('action','policy_create','id',pg_temp.wid('policy'),
 'purpose','Synthetic Wave 4 acceptance cycle'),0,'policy'));
select is((select response#>>'{entity,version}' from hr_response where name='policy'),'1','AC-402 policy version one');
select is(pg_temp.hr(jsonb_build_object('action','policy_create','id',pg_temp.wid('policy'),
 'purpose','Synthetic Wave 4 acceptance cycle'),0,'policy'),(select response from hr_response where name='policy'),'AC-402 exact policy replay');
select throws_ok($$select pg_temp.hr(pg_temp.hp(),0,'profile-before-worker')$$,'55000','HR_RETENTION_WORKER_UNAVAILABLE','AC-402 no content before worker');
reset role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
select api.people_hr_worker_register(repeat('a',64),repeat('b',64));
reset role;
select pg_temp.wactor('creator');
set local role authenticated;
insert into hr_response values('profile',pg_temp.hr(pg_temp.hp(),0,'profile'));
select is((select response#>>'{entity,version}' from hr_response where name='profile'),'1','AC-402 contact version one');
select is(pg_temp.hr(pg_temp.hp(),0,'profile'),(select response from hr_response where name='profile'),'AC-402 exact private replay');
select throws_ok($$select pg_temp.hr(pg_temp.hp()||jsonb_build_object('reason','changed'),0,'profile')$$,'22023','IDEMPOTENCY_MISMATCH','AC-402 changed private body denied');
select throws_ok($$select pg_temp.hr(pg_temp.hp()||jsonb_build_object('body',jsonb_build_object('salary','50')),1,'profile-salary')$$,
 '22023','HR_FIELDS_INVALID','AC-402 compensation fields denied');
select throws_ok($$select pg_temp.hr(pg_temp.hp()||jsonb_build_object('revision_id',pg_temp.wid('private.stale')),0,'profile-stale')$$,
 '40001','VERSION_CONFLICT','AC-402 stale private version denied');
select is(api.people_hr_profile(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),
 pg_temp.wid('employee'))#>>'{profile,body,postal_address}','SYNTHETIC_PRIVATE_MARKER','AC-402 dedicated profile read');
insert into hr_response values('export-profile',pg_temp.hr(pg_temp.he('export-profile','profile','employee',1,'private.r1'),0,'export-profile'));
select is(pg_temp.hr(pg_temp.he('export-profile','profile','employee',1,'private.r1'),0,'export-profile'),
 (select response from hr_response where name='export-profile'),'AC-402 exact export preparation replay');
insert into hr_response values('profile2',pg_temp.hr(pg_temp.hp()||jsonb_build_object('revision_id',pg_temp.wid('private.r2'),
 'body',jsonb_build_object('postal_address','SYNTHETIC_PRIVATE_NEW')),1,'profile2'));
select is(api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-profile'))
 #>>'{body,postal_address}','SYNTHETIC_PRIVATE_MARKER','AC-402 export freezes original revision despite later edits');
select throws_ok($$select pg_temp.hr(pg_temp.he('export-stale','profile','employee',1,'private.r1'),0,'export-stale')$$,
 '40001','VERSION_CONFLICT','AC-402 stale export preparation denied');
select pg_temp.wactor('creator','aal1');
select throws_ok($$select api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-profile'))$$,
 '42501',null,'AC-402 export delivery rechecks MFA');
select pg_temp.wactor('creator');
select ok((api.people_employee_detail(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),
 pg_temp.wid('employee'),pg_temp.wdate()))::text not like '%SYNTHETIC_PRIVATE_MARKER%','AC-402 operational detail redacted');
select pg_temp.wactor('reader');
select throws_ok($$select api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-profile'))$$,
 '42501','HR_EXPORT_DENIED','AC-402 another actor cannot retrieve export');
select throws_ok($$select api.people_hr_profile(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))$$,
 '42501',null,'AC-402 ordinary directory cannot read private contact');
select pg_temp.wactor('creator','aal1');
select throws_ok($$select pg_temp.hr(pg_temp.hp(),0,'profile')$$,'42501',null,'AC-402 MFA checked before replay');
select pg_temp.wactor('creator');
select throws_ok($$select api.people_hr_profile(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch2'),pg_temp.wid('employee'))$$,
 '42501','HR_SCOPE_DENIED','AC-402 private branch ancestry required');
reset role;
select ok(not exists(select 1 from audit.events where tenant_id=pg_temp.wid('tenant') and
 (before_context::text||after_context::text||metadata::text) like '%SYNTHETIC_PRIVATE%'),'AC-402 generic audit redacted');
select ok(not exists(select 1 from core.command_receipts where tenant_id=pg_temp.wid('tenant')
 and response::text like '%SYNTHETIC_PRIVATE%'),'AC-402 generic receipts redacted');
select ok(not exists(select 1 from core.outbox_events where tenant_id=pg_temp.wid('tenant')
 and payload::text like '%SYNTHETIC_PRIVATE%'),'AC-402 generic outbox redacted');
select throws_ok($$update people_private.profile_revisions set body='{}' where id=pg_temp.wid('private.r1')$$,
 '55000','HR_HISTORY_IMMUTABLE','AC-402 private history immutable');
select throws_ok($$update people_private.exports set revision_id=pg_temp.wid('private.r2') where id=pg_temp.wid('export-profile')$$,
 '55000','HR_HISTORY_IMMUTABLE','AC-402 prepared export lineage immutable');
delete from core.role_permissions where role_id=pg_temp.wid('creator.role') and permission_code='people.hr.export';
set local role authenticated;
select throws_ok($$select api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-profile'))$$,
 '42501',null,'AC-402 capability loss denies export delivery');
reset role;
insert into core.role_permissions(tenant_id,role_id,permission_code)
 values(pg_temp.wid('tenant'),pg_temp.wid('creator.role'),'people.hr.export');
delete from core.role_permissions where role_id=pg_temp.wid('creator.role') and permission_code='people.hr.private.manage';
set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.hp(),0,'profile')$$,'42501',null,'AC-402 capability loss denies replay');
reset role;
insert into core.role_permissions(tenant_id,role_id,permission_code)
 values(pg_temp.wid('tenant'),pg_temp.wid('creator.role'),'people.hr.private.manage');
update billing.plan_entitlements set enabled=false where plan_code='w4_integrated_rollback' and entitlement_code='module.people';
set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.hp(),0,'profile')$$,'42501','PEOPLE_ENTITLEMENT_REQUIRED','AC-402 entitlement loss denies replay');
reset role;
update billing.plan_entitlements set enabled=true where plan_code='w4_integrated_rollback' and entitlement_code='module.people';
set local role authenticated;
insert into hr_response values('manager-link',pg_temp.hr(pg_temp.hl('manager','reviewer','manager-link'),0,'manager-link'));
select throws_ok($$select pg_temp.hr(pg_temp.haction('link_accept','manager-link','manager'),1,'wrong-target')$$,
 '42501','HR_LINK_TARGET_DENIED','AC-404 HR cannot accept for another user');
select pg_temp.wactor('reviewer');
insert into hr_response values('manager-accept',pg_temp.hr(pg_temp.haction('link_accept','manager-link','manager'),1,'manager-accept'));
select is((select response#>>'{entity,version}' from hr_response where name='manager-accept'),'2','AC-404 exact target acceptance');
select pg_temp.wactor('creator');
select throws_ok($$select pg_temp.hr(pg_temp.hl('third','reviewer','duplicate-user'),0,'duplicate-user')$$,
 '55000','HR_LINK_ALREADY_EXISTS','AC-404 one active employee per tenant user');
insert into hr_response values('subject-link',pg_temp.hr(pg_temp.hl('employee','reader','subject-link'),0,'subject-link'));
select pg_temp.wactor('reader');
insert into hr_response values('subject-accept',pg_temp.hr(pg_temp.haction('link_accept','subject-link','employee'),1,'subject-accept'));
select throws_ok($$select api.people_hr_self(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'))$$,
 '42501',null,'AC-404 account link grants no self permission');
reset role;
insert into core.role_permissions(tenant_id,role_id,permission_code) values(pg_temp.wid('tenant'),pg_temp.wid('reader.role'),'people.self.view');
set local role authenticated;
select is(api.people_hr_self(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'))->>'employee_id',
 pg_temp.wid('employee')::text,'AC-404 dedicated self projection');
select pg_temp.wactor('creator');
insert into hr_response values('review',pg_temp.hr(pg_temp.hreview(),0,'review'));
select pg_temp.wactor('reader');
select is(jsonb_array_length(api.people_hr_reviews(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),
 pg_temp.wid('employee'))->'items'),0,'AC-404 subject cannot see draft review');
select pg_temp.wactor('creator');
insert into hr_response values('submit',pg_temp.hr(pg_temp.haction('review_submit','review','employee'),1,'submit'));
select throws_ok($$select pg_temp.hr(pg_temp.haction('review_decide','review','employee')||'{"private_text":"Synthetic"}',2,'self-review')$$,
 '42501','HR_INDEPENDENT_REVIEWER_REQUIRED','AC-404 author cannot decide');
select pg_temp.wactor('reviewer');
insert into hr_response values('decide',pg_temp.hr(pg_temp.haction('review_decide','review','employee')||'{"private_text":"SYNTHETIC_PRIVATE_DECISION"}',2,'decide'));
select pg_temp.wactor('reader');
select is(api.people_hr_reviews(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))#>>'{items,0,status}',
 'reviewed','AC-404 subject sees shared revision');
insert into hr_response values('acknowledge',pg_temp.hr(pg_temp.haction('review_acknowledge','review','employee'),3,'acknowledge'));
select pg_temp.wactor('reviewer');
insert into hr_response values('close',pg_temp.hr(pg_temp.haction('review_close','review','employee'),4,'close'));
select is((select response#>>'{entity,version}' from hr_response where name='close'),'5','AC-404 acknowledgement then independent closure');
insert into hr_response values('export-review',pg_temp.hr(pg_temp.he('export-review','review','review',5,'review.r1'),0,'export-review'));
select is(api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-review'))
 #>>'{body,objectives,0}','SYNTHETIC_PRIVATE_OBJECTIVE','AC-402 separately authorized review export');
select pg_temp.wactor('creator');
insert into hr_response values('revise',pg_temp.hr(pg_temp.haction('review_revise','review','employee')||
 jsonb_build_object('revision_id',pg_temp.wid('review.r2'),'body',jsonb_build_object('objectives',jsonb_build_array('Revised synthetic objective')),
 'reason','Synthetic revision'),5,'revise'));
select is(api.people_hr_reviews(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))#>>'{items,0,status}',
 'draft','AC-404 new revision needs resubmission');
insert into hr_response values('revoke',pg_temp.hr(pg_temp.haction('link_revoke','subject-link','employee'),2,'revoke'));
select pg_temp.wactor('reader');
select throws_ok($$select pg_temp.hr(pg_temp.haction('link_accept','subject-link','employee'),1,'subject-accept')$$,
 '42501','HR_LINK_TARGET_DENIED','AC-404 revoked link acceptance replay denied');
select throws_ok($$select api.people_hr_self(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'))$$,
 '42501','HR_ACTIVE_LINK_REQUIRED','AC-404 revoked self projection denied');
select pg_temp.wactor('creator');
insert into hr_response values('document',pg_temp.hr(jsonb_build_object('action','document_reserve','id',pg_temp.wid('document'),
 'employee_id',pg_temp.wid('employee'),'classification','contact-support','purpose','Synthetic support',
 'mime','text/plain','byte_size',3,'checksum',repeat('c',64)),0,'document'));
select throws_ok($$select pg_temp.hr(pg_temp.haction('document_complete','document','employee'),1,'unverified')$$,
 '55000','HR_UPLOAD_VERIFICATION_REQUIRED','AC-402 no unverified object activation');
insert into hr_response values('ticket',api.people_hr_document_ticket(pg_temp.wid('tenant'),pg_temp.wid('entity'),
 pg_temp.wid('branch'),pg_temp.wid('employee'),pg_temp.wid('document'),'upload'));
reset role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
insert into hr_response values('service-document',api.people_hr_service_document(
 (select (response->>'ticket_id')::uuid from hr_response where name='ticket'),pg_temp.wid('creator')));
select throws_ok($$select api.people_hr_service_document((select (response->>'ticket_id')::uuid from hr_response where name='ticket'),
 pg_temp.wid('creator'))$$,'42501','HR_DOCUMENT_DENIED','AC-402 document ticket single use');
select throws_ok($$select api.people_hr_service_verify_upload((select (response->>'ticket_id')::uuid from hr_response where name='ticket'),
 pg_temp.wid('creator'),repeat('d',64),3)$$,'22023','HR_DOCUMENT_BYTES_MISMATCH','AC-402 exact checksum required');
select api.people_hr_service_verify_upload((select (response->>'ticket_id')::uuid from hr_response where name='ticket'),
 pg_temp.wid('creator'),repeat('c',64),3);
reset role;
select pg_temp.wactor('creator');
set local role authenticated;
insert into hr_response values('complete',pg_temp.hr(pg_temp.haction('document_complete','document','employee'),1,'complete'));
select ok(api.people_hr_documents(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))::text
 not like '%object_path%','AC-402 path excluded from document projection');
insert into hr_response values('revoked-ticket',api.people_hr_document_ticket(pg_temp.wid('tenant'),pg_temp.wid('entity'),
 pg_temp.wid('branch'),pg_temp.wid('employee'),pg_temp.wid('document'),'download'));
reset role;
update core.memberships set status='suspended' where id=pg_temp.wid('creator.membership');
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
select throws_ok($$select api.people_hr_service_document((select (response->>'ticket_id')::uuid from hr_response where name='revoked-ticket'),
 pg_temp.wid('creator'))$$,'42501','HR_DOCUMENT_DENIED','AC-402 new document access rechecks membership');
reset role;
update core.memberships set status='active' where id=pg_temp.wid('creator.membership');
select pg_temp.wactor('creator');
set local role authenticated;
insert into hr_response values('hold',pg_temp.hr(jsonb_build_object('action','hold','id',pg_temp.wid('policy'),
 'reason','Synthetic legal hold','review_date',pg_temp.wdate()+5),1,'hold'));
select throws_ok($$select pg_temp.hr(pg_temp.haction('erase_request','employee','employee'),0,'held-erase')$$,
 '55000','HR_LEGAL_HOLD','AC-402 legal hold blocks erasure');
insert into hr_response values('release',pg_temp.hr(jsonb_build_object('action','release_hold','id',pg_temp.wid('policy'),
 'reason','Synthetic hold review'),2,'release'));
insert into hr_response values('erase',pg_temp.hr(pg_temp.haction('erase_request','employee','employee'),0,'erase'));
select throws_ok($$select api.people_hr_profile(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))$$,
 '55000','HR_CONTENT_EXPIRED','AC-402 erasure expires access before storage cleanup');
select throws_ok($$select api.people_hr_export_content(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('export-profile'))$$,
 '55000','HR_CONTENT_EXPIRED','AC-402 prepared exports cannot retrieve erased content');
select throws_ok($$select api.people_hr_access(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'),'people.hr.private.manage')$$,
 '55000','HR_CONTENT_EXPIRED','AC-402 local decrypt preflight rejects expired private content');
select ok(api.people_hr_own_receipt(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('profile')) is not null,
 'AC-402 minimal own receipt resolves expired local body');
reset role;
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
select throws_ok($$select api.people_hr_worker_claim(51)$$,'22023','HR_WORKER_LIMIT','AC-402 worker bounded');
insert into hr_response values('claim',api.people_hr_worker_claim(50));
select is(jsonb_array_length((select response->'items' from hr_response where name='claim')),1,'AC-402 one bounded employee purge');
select api.people_hr_worker_complete((select (response#>>'{items,0,job_id}')::uuid from hr_response where name='claim'),
 (select (response#>>'{items,0,lease_id}')::uuid from hr_response where name='claim'));
select is(api.people_hr_worker_complete((select (response#>>'{items,0,job_id}')::uuid from hr_response where name='claim'),
 (select (response#>>'{items,0,lease_id}')::uuid from hr_response where name='claim'))->>'complete','true','AC-402 purge completion replay');
reset role;
select pg_temp.wactor('creator');
set local role authenticated;
select is(api.people_hr_erasure_status(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))
 #>>'{items,0,status}','complete','AC-402 authorized native erasure status reports actual completion');
select is(api.people_hr_erasure_status(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('employee'))
 #>>'{items,0,completion_actor_kind}','system','AC-402 native completion preserves truthful system actor');
reset role;
select ok((select bool_and(body is null and reason is null and redacted_at is not null) from people_private.profile_revisions
 where employee_id=pg_temp.wid('employee')),'AC-402 contact content erased');
select ok((select bool_and(body is null and reason is null and redacted_at is not null) from people_private.review_revisions
 where employee_id=pg_temp.wid('employee')),'AC-402 review content erased');
select ok((select bool_and(private_text is null and redacted_at is not null) from people_private.review_events
 where employee_id=pg_temp.wid('employee')),'AC-402 decisions redacted');
select is((select status||':'||coalesce(object_path,'NULL') from people_private.documents where id=pg_temp.wid('document')),
 'erased:NULL','AC-402 document path erased');
select is((select actor_kind from people_private.erasure_events where employee_id=pg_temp.wid('employee')),
 'system','AC-402 truthful background actor');
select is((select requested_by::text from people_private.erasure_events where employee_id=pg_temp.wid('employee')),
 pg_temp.wid('creator')::text,'AC-402 truthful requesting actor');
select ok(not exists(select 1 from audit.events where tenant_id=pg_temp.wid('tenant') and
 (before_context::text||after_context::text||metadata::text) like '%SYNTHETIC_PRIVATE%'),'AC-402 review and erasure audit remains redacted');
select ok(not exists(select 1 from core.command_receipts where tenant_id=pg_temp.wid('tenant') and response::text
 like '%SYNTHETIC_PRIVATE%'),'AC-402 all private receipts remain redacted');

select pg_temp.wactor('creator');
set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.hl('third','creator','bad-membership')||
 jsonb_build_object('membership_id',pg_temp.wid('reviewer.membership')),0,'bad-membership')$$,
 '42501','HR_EXACT_MEMBERSHIP_REQUIRED','AC-404 membership/user pair must match exactly');
insert into hr_response values('third-link',pg_temp.hr(pg_temp.hl('third','creator','third-link'),0,'third-link'));
reset role;
update people_private.account_links set expires_at=now()-interval '1 second' where id=pg_temp.wid('third-link');
set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.haction('link_accept','third-link','third'),1,'expired-accept')$$,
 '42501','HR_LINK_TARGET_DENIED','AC-404 pending link expires after 24 hours');
insert into hr_response values('third-reproposal',pg_temp.hr(pg_temp.hl('third','creator','third-reproposal'),0,'third-reproposal'));
select is(api.people_hr_links(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('third'))#>>'{items,0,employee_id}',
 null::text,'AC-404 link projection does not serialize unrelated private fields');
insert into hr_response values('manager-revoke',pg_temp.hr(pg_temp.haction('link_revoke','manager-link','manager'),2,'manager-revoke'));
select pg_temp.wactor('reviewer');
select throws_ok($$select pg_temp.hr(pg_temp.haction('review_decide','review','employee')||
 '{"private_text":"SYNTHETIC_PRIVATE_DECISION"}',2,'decide')$$,
 '42501','HR_INDEPENDENT_REVIEWER_REQUIRED','AC-404 revoked reviewer link denies decision replay');
reset role;
select pg_temp.wactor('creator');
create function pg_temp.fail_hr_outbox() returns trigger language plpgsql as $$begin
 if new.command_id=pg_temp.wid('private-late') then raise exception using errcode='P0001',message='SYNTHETIC_HR_LATE_FAILURE';end if;
 return new;
end $$;
create trigger synthetic_hr_late_failure before insert on core.outbox_events for each row execute function pg_temp.fail_hr_outbox();
set local role authenticated;
select throws_ok($$select pg_temp.hr(pg_temp.hp()||jsonb_build_object('id',pg_temp.wid('third'),'employee_id',pg_temp.wid('third'),
 'revision_id',pg_temp.wid('third.private')),0,'private-late')$$,
 'P0001','SYNTHETIC_HR_LATE_FAILURE','AC-402 private late outbox failure aborts whole command');
reset role;
drop trigger synthetic_hr_late_failure on core.outbox_events;
select is((select count(*) from people_private.profiles where employee_id=pg_temp.wid('third')),0::bigint,'AC-402 late failure leaves no contact');
select is((select count(*) from audit.events where command_id=pg_temp.wid('private-late')),0::bigint,'AC-402 late failure leaves no audit');
select is((select count(*) from core.command_receipts where command_id=pg_temp.wid('private-late')),0::bigint,'AC-402 late failure leaves no receipt');
set local role authenticated;
insert into hr_response values('third-profile',pg_temp.hr(pg_temp.hp()||jsonb_build_object('id',pg_temp.wid('third'),
 'employee_id',pg_temp.wid('third'),'revision_id',pg_temp.wid('third.private')),0,'third-profile'));
insert into hr_response values('cycle-close',pg_temp.hr(jsonb_build_object('action','cycle_close','id',pg_temp.wid('policy'),
 'closed_at',to_char(now()-interval '31 days','YYYY-MM-DD"T"HH24:MI:SS"Z"')),3,'cycle-close'));
select throws_ok($$select api.people_hr_profile(pg_temp.wid('tenant'),pg_temp.wid('entity'),pg_temp.wid('branch'),pg_temp.wid('third'))$$,
 '55000','HR_CONTENT_EXPIRED','AC-402 explicit cycle close expires content after 30 days');
reset role;
select ok((select digest from people_private.profile_revisions where id=pg_temp.wid('third.private'))<>
 encode(extensions.digest(convert_to((select body::text from people_private.profile_revisions where id=pg_temp.wid('third.private')),'UTF8'),'sha256'),'hex'),
 'AC-402 private digest is keyed rather than a reversible dictionary fingerprint');
select set_config('request.jwt.claims','{"role":"service_role"}',true);
set local role service_role;
insert into hr_response values('expired-claim',api.people_hr_worker_claim(50));
select is(jsonb_array_length((select response->'items' from hr_response where name='expired-claim')),1,'AC-402 expired cycle creates bounded purge');
reset role;
