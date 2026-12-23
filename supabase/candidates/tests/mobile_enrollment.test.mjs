import assert from 'node:assert/strict';
import {createHash,randomBytes,randomUUID} from 'node:crypto';

// Mobile enrollment (20261211090000_mobile_enrollment.sql). Runs inside a
// transaction on an isolated install of every tracked migration and pending
// candidate. Builds its own organization; no hosted database is touched.
export async function exercise(db,checks){
 const one=async(sql,args=[])=>(await db.query(sql,args)).rows[0];
 const scalar=async(sql,args=[])=>Object.values(await one(sql,args))[0];
 const check=(name,value)=>{assert.ok(value,name);checks.push(name);};
 const reject=async(name,code,work,message)=>{
  await db.exec('savepoint attack');let caught;try{await work();}catch(e){caught=e;}
  await db.exec('rollback to savepoint attack;release savepoint attack');
  assert.equal(caught?.code,code,name+': '+(caught?.message??'allowed'));
  if(message!==undefined)assert.equal(caught?.message,message,name+': unexpected rejection reason');
  checks.push(name);
 };
 const sha=value=>createHash('sha256').update(value).digest('hex');
 const ids=Object.fromEntries(['owner','branchHr','salesLead','outsider','tenant','entity','branchA','branchB',
  'e1','e2','e3','s1','s2','s3','ownerRole','branchRole','salesRole','mOwner','mBranch','mSales'].map(k=>[k,randomUUID()]));
 const sessions=new Map([ids.owner,ids.branchHr,ids.salesLead,ids.outsider].map(id=>[id,randomUUID()]));
 const root=async()=>{await db.exec('reset role');await db.query("select set_config('request.jwt.claims','',true)");};
 const as=async(user,aal='aal2',session=sessions.get(user))=>{
  await db.exec('reset role');
  await db.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:user,aal,session_id:session,role:'authenticated'})]);
  await db.exec('set local role authenticated');
 };
 // Internal schemas (employee_self, people) are called as the owner with the caller's claims, as the self-service suite does.
 const claims=async(user,aal,session)=>{await db.exec('reset role');
  await db.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({sub:user,aal,session_id:session,role:'authenticated'})]);};
 const service=async()=>{
  await db.exec('reset role');
  await db.query("select set_config('request.jwt.claims',$1,true)",[JSON.stringify({role:'service_role'})]);
  await db.exec('set local role service_role');
 };
 const t=ids.tenant,e=ids.entity,A=ids.branchA,B=ids.branchB;

 // Organization, package, staff and roster -----------------------------------
 await root();
 for(const id of [ids.owner,ids.branchHr,ids.salesLead,ids.outsider])
  await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",[id,'staff-'+id.slice(0,8)+'@enroll.invalid']);
 for(const [user,session] of sessions) await db.query('insert into auth.sessions(id,user_id) values($1,$2)',[session,user]);
 await db.query("insert into core.tenants(id,name,slug,status,created_by) values($1,'Enrollment Org','enrollment-fixture','active',$2)",[t,ids.owner]);
 await db.query("insert into core.legal_entities(id,tenant_id,name,code,timezone,created_by) values($1,$2,'Enrollment Co','ENRCO','UTC',$3)",[e,t,ids.owner]);
 await db.query("insert into core.branches(id,tenant_id,legal_entity_id,name,code,created_by) values($1,$3,$4,'Branch A','BRA',$5),($2,$3,$4,'Branch B','BRB',$5)",[A,B,t,e,ids.owner]);
 await db.query("insert into billing.plans(code,name) values('enrollment_fixture','Enrollment fixture')");
 await db.query("insert into billing.plan_entitlements(plan_code,entitlement_code,enabled) values('enrollment_fixture','module.people',true),('enrollment_fixture','module.field_sales',true)");
 await db.query("insert into billing.tenant_subscriptions(tenant_id,plan_code,status,seats,trial_ends_at) values($1,'enrollment_fixture','trialing',12,now()+interval '5 days')",[t]);
 await db.query("insert into core.roles(id,tenant_id,code,name) values($1,$4,'enroll_admin','Enrollment admin'),($2,$4,'branch_hr','Branch HR'),($3,$4,'sales_lead','Sales lead')",
  [ids.ownerRole,ids.branchRole,ids.salesRole,t]);
 await db.query(`insert into core.role_permissions(tenant_id,role_id,permission_code) values
  ($1,$2,'people.enrollment.manage'),($1,$2,'people.enrollment.review'),($1,$2,'sales.field.enrollment.manage'),($1,$2,'sales.field.enrollment.review'),
  ($1,$3,'people.enrollment.review'),($1,$4,'sales.field.enrollment.review')`,[t,ids.ownerRole,ids.branchRole,ids.salesRole]);
 await db.query("insert into core.memberships(id,tenant_id,user_id) values($1,$4,$5),($2,$4,$6),($3,$4,$7)",
  [ids.mOwner,ids.mBranch,ids.mSales,t,ids.owner,ids.branchHr,ids.salesLead]);
 await db.query(`insert into core.role_assignments(tenant_id,membership_id,role_id,legal_entity_id,branch_id,created_by) values
  ($1,$2,$3,null,null,$8),($1,$4,$5,$9,$10,$8),($1,$6,$7,$9,$11,$8)`,
  [t,ids.mOwner,ids.ownerRole,ids.mBranch,ids.branchRole,ids.mSales,ids.salesRole,ids.owner,e,A,B]);
 const hire=async(employee,spell,code,name,branch)=>{
  await db.query('insert into people.employees(id,tenant_id,legal_entity_id,code,display_name,created_by,updated_by) values($1,$2,$3,$4,$5,$6,$6)',[employee,t,e,code,name,ids.owner]);
  await db.query('insert into people.employment_spells(id,tenant_id,legal_entity_id,employee_id,start_date,created_by) values($1,$2,$3,$4,current_date-30,$5)',[spell,t,e,employee,ids.owner]);
  await db.query(`insert into people.employment_assignments(id,tenant_id,legal_entity_id,employee_id,spell_id,branch_id,start_date,job_title,employment_type,created_by)
   values($1,$2,$3,$4,$5,$6,current_date-30,'Fixture','permanent',$7)`,[randomUUID(),t,e,employee,spell,branch,ids.owner]);
 };
 await hire(ids.e1,ids.s1,'ENR-1','Official Name One',A);
 await hire(ids.e2,ids.s2,'ENR-2','Official Name Two',A);
 await hire(ids.e3,ids.s3,'ENR-3','Official Name Three',B);

 // Shared login --------------------------------------------------------------
 const setLogin=(app,username,password)=>scalar('select api.mobile_enrollment_set_login($1,$2,$3,$4)',[t,app,username,password]);
 await reject('setting the shared login needs MFA','42501',async()=>{await as(ids.owner,'aal1');await setLogin('employee','enroll-hr','Correct-horse-1');},'ENROLLMENT_MFA_REQUIRED');
 await reject('a branch-scoped reviewer cannot set the organization login','42501',async()=>{await as(ids.branchHr);await setLogin('employee','enroll-hr','Correct-horse-1');},'ENROLLMENT_FORBIDDEN');
 await reject('a weak shared password is refused','22023',async()=>{await as(ids.owner);await setLogin('employee','enroll-hr','short');},'ENROLLMENT_PASSWORD_WEAK');
 await as(ids.owner);
 const set=await setLogin('employee','Enroll-HR','Correct-horse-1');
 check('the owner sets the Employee app login with a normalized username',set.username==='enroll-hr'&&set.version===1);
 await setLogin('sales','enroll-sales','Sales-horse-22');
 await root();
 check('the password is stored only as a bcrypt hash',
  await scalar("select bool_and(password_hash ~ '^\\$2[abxy]\\$10\\$' and password_hash !~ 'horse') from mobile_enrollment.logins where tenant_id=$1",[t]));
 await reject('a client cannot read the logins table','42501',async()=>{await as(ids.owner);await db.query('select * from mobile_enrollment.logins');});
 await reject('a client cannot call the service verification','42501',async()=>{await as(ids.owner);await scalar("select api.mobile_enrollment_verify_login('employee','enroll-hr','Correct-horse-1',$1)",[sha('x')]);});
 await reject('anonymous callers cannot verify either','42501',async()=>{await db.exec('reset role');await db.exec('set local role anon');await scalar("select api.mobile_enrollment_verify_login('employee','enroll-hr','Correct-horse-1',$1)",[sha('x')]);});

 const verify=async(app,username,password)=>{await service();const ticket=randomBytes(32).toString('base64url');
  return {ticket,hash:sha(ticket),result:await scalar('select api.mobile_enrollment_verify_login($1,$2,$3,$4)',[app,username,password,sha(ticket)])};};
 const unknown=await verify('employee','nobody-here','Correct-horse-1');
 check('an unknown username gets the same answer as a wrong password',unknown.result.result==='invalid');
 for(let attempt=1;attempt<=4;attempt++){
  const wrong=await verify('employee','enroll-hr','Wrong-horse-'+attempt);
  assert.equal(wrong.result.result,'invalid');
 }
 check('four wrong passwords are counted without locking',
  (await (async()=>{await root();return scalar("select failed_attempts from mobile_enrollment.logins where tenant_id=$1 and app='employee'",[t]);})())===4);
 const fifth=await verify('employee','enroll-hr','Wrong-horse-5');
 check('the fifth wrong password locks the shared login',fifth.result.result==='locked'&&fifth.result.locked_until);
 const whileLocked=await verify('employee','enroll-hr','Correct-horse-1');
 check('the right password is refused while locked and no ticket is issued',whileLocked.result.result==='locked'&&
  (await (async()=>{await root();return scalar('select count(*)::int from mobile_enrollment.tickets where tenant_id=$1',[t]);})())===0);
 check('failed and locked attempts are recorded',
  (await scalar("select count(*)::int from mobile_enrollment.events where tenant_id=$1 and event_type in ('login_failed','login_locked')",[t]))===5);
 await as(ids.owner);
 check('the manager sees the lock',(await scalar('select api.mobile_enrollment_login_status($1,$2)',[t,'employee'])).locked_until);
 await root();
 await db.query("update mobile_enrollment.logins set locked_until=now()-interval '1 second' where tenant_id=$1 and app='employee'",[t]);
 const ok=await verify('employee','enroll-hr','Correct-horse-1');
 check('after the lock period the right password issues a ticket with the organization branches',
  ok.result.result==='ok'&&ok.result.branches.length===2&&ok.result.organization==='Enrollment Org'&&!JSON.stringify(ok.result).includes('$2'));
 const salesTicket=(await verify('sales','enroll-sales','Sales-horse-22'));
 check('the Sales app login is separate',salesTicket.result.result==='ok');
 await reject('an Employee ticket does not open the Sales app','42501',async()=>{await service();await scalar('select api.mobile_enrollment_check_ticket($1,$2)',[ok.hash,'sales']);},'ENROLLMENT_TICKET_INVALID');

 // Submissions ---------------------------------------------------------------
 const device=()=>{const key=randomBytes(91).toString('base64');return {key,fp:sha(Buffer.from(key,'base64'))};};
 const submit=async(ticketHash,app,dev,fields={})=>{
  const submission=fields.submission??randomUUID(),secret=randomBytes(32).toString('base64url');
  await service();
  const result=await scalar('select api.mobile_enrollment_submit($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)',[ticketHash,app,submission,fields.branch??A,
   fields.name??'Asha',fields.photo??`${app}/${dev.fp}/${submission}.jpg`,fields.number??null,fields.mobile??null,dev.key,
   fields.info??{model:'Pixel 8',os:'android',app_version:'0.6.0'},sha(secret)]);
  return {...result,secret,submission};
 };
 const status=async(request,secret)=>{await service();return scalar('select api.mobile_enrollment_status($1,$2)',[request,sha(secret)]);};
 const d1=device(),d2=device(),d3=device(),d4=device(),d5=device();
 const first=await submit(ok.hash,'employee',d1,{name:'Asha P',number:'ENR-1',mobile:'+94 77 123 4567'});
 check('a phone submits a pending request',first.status==='pending'&&first.replay===false);
 const replay=await submit(ok.hash,'employee',d1,{name:'Asha P',number:'ENR-1',submission:first.submission});
 check('an interrupted submission retried with the same submission id returns the same request',
  replay.request_id===first.request_id&&replay.replay===true&&replay.submissions===1);
 await reject('the request secret from before the retry no longer reads the status','42501',()=>status(first.request_id,first.secret),'ENROLLMENT_REQUEST_NOT_FOUND');
 check('the new request secret reads the status',(await status(first.request_id,replay.secret)).status==='pending');
 const duplicate=await submit(ok.hash,'employee',d1,{name:'Asha Perera',mobile:'077-123 4567'.replace(/^0/,'+94')});
 check('a duplicate submission from the same phone updates the same request',
  duplicate.request_id===first.request_id&&duplicate.submissions===2);
 await root();
 check('one open request per phone',(await scalar('select count(*)::int from mobile_enrollment.requests where device_fingerprint=$1',[d1.fp]))===1);
 check('the replaced photo is queued for deletion',
  (await scalar('select count(*)::int from mobile_enrollment.photo_purge_queue where path=$1',[`employee/${d1.fp}/${first.submission}.jpg`]))===1);
 check('the display name is kept apart from the official HR name',
  (await scalar('select display_name from mobile_enrollment.requests where id=$1',[first.request_id]))==='Asha Perera'&&
  (await scalar('select display_name from people.employees where id=$1',[ids.e1]))==='Official Name One');
 check('the mobile number is normalized',(await scalar('select mobile_number from mobile_enrollment.requests where id=$1',[first.request_id]))==='+94771234567');
 await reject('a wrong request secret cannot read the status','42501',()=>status(first.request_id,'not-the-secret'),'ENROLLMENT_REQUEST_NOT_FOUND');
 await reject('an unknown request id gives the same answer','42501',()=>status(randomUUID(),duplicate.secret),'ENROLLMENT_REQUEST_NOT_FOUND');
 await reject('a photo path outside the phone folder is refused','22023',()=>submit(ok.hash,'employee',d2,{photo:`employee/${d1.fp}/${randomUUID()}.jpg`}),'ENROLLMENT_PHOTO_INVALID');
 await reject('unknown device details are refused','22023',()=>submit(ok.hash,'employee',d2,{info:{imei:'123'}}),'ENROLLMENT_FIELDS_INVALID');
 await reject('a branch of another organization is refused','22023',()=>submit(ok.hash,'employee',d2,{branch:randomUUID()}),'ENROLLMENT_BRANCH_INVALID');
 await reject('a made-up ticket is refused','42501',()=>submit(sha('forged'),'employee',d2),'ENROLLMENT_TICKET_INVALID');
 const second=await submit(ok.hash,'employee',d2,{name:'Ravi'});
 const third=await submit(ok.hash,'employee',d3,{name:'Ravi again'});
 const fromB=await submit(ok.hash,'employee',d4,{name:'Kamal',branch:B});
 const sales=await submit(salesTicket.hash,'sales',d5,{name:'Kamal Sales',branch:B});

 // Review and branch scope ---------------------------------------------------
 const queue=async(user,app='employee',state='pending')=>{await as(user);return scalar('select api.mobile_enrollment_queue($1,$2,$3)',[t,app,state]);};
 const version=async id=>{await root();return Number(await scalar('select version from mobile_enrollment.requests where id=$1',[id]));};
 const decide=async(user,id,decision,extra={})=>{const v=extra.version??await version(id);await as(user);
  return scalar('select api.mobile_enrollment_decide($1,$2,$3,$4,$5,$6)',[id,decision,v,extra.note??null,extra.employee??null,extra.branch??null]);};
 const branchQueue=await queue(ids.branchHr);
 const page=(branch,time=null,id=null,request=null)=>scalar(
  "select api.mobile_enrollment_review_page($1,'employee',$2,$3,'pending',$4,$5,$6)",[t,e,branch,request,time,id]);
 const roster=(request,version,query)=>scalar('select api.mobile_enrollment_roster($1,$2,$3)',[request,version,query]);
 const [start,...rest]=await page(A);
 assert.deepEqual([start,...rest],branchQueue);
 assert.deepEqual(await page(A,start.submitted_at,start.request_id),rest);
 assert.deepEqual(await page(A,null,null,fromB.request_id),[]);
 await reject('the review page refuses another branch','42501',()=>page(B),'ENROLLMENT_FORBIDDEN');
 await reject('roster search requires access to the request branch','42501',()=>roster(fromB.request_id,1,'ENR'),'ENROLLMENT_FORBIDDEN');
 await reject('roster search refuses stale requests','40001',()=>roster(start.request_id,0,'ENR'),'ENROLLMENT_VERSION_CONFLICT');
 const matches=await roster(start.request_id,start.version,'enr');
 assert.deepEqual(matches.map(m=>m.id),[ids.e1,ids.e2]);
 assert.deepEqual(Object.keys(matches[0]).sort(),['code','display_name','exact_match','id']);
 await as(ids.owner,'aal1');
 await reject('roster search needs MFA','42501',()=>roster(start.request_id,start.version,'ENR'),'ENROLLMENT_MFA_REQUIRED');
 await reject('the review page needs MFA','42501',()=>page(A),'ENROLLMENT_MFA_REQUIRED');
 await as(ids.branchHr);
 check('a branch reviewer sees only their branch requests',
  branchQueue.length===3&&branchQueue.every(x=>x.branch_id===A)&&!branchQueue.some(x=>x.request_id===fromB.request_id));
 check('the queue never carries photo paths, keys or secrets',
  !JSON.stringify(branchQueue).includes('.jpg')&&!JSON.stringify(branchQueue).includes(d1.key.slice(0,20))&&!JSON.stringify(branchQueue).includes('secret'));
 check('an organization reviewer sees every branch',(await queue(ids.owner)).length===4);
 await reject('a Sales reviewer cannot open the Employee queue','42501',()=>queue(ids.salesLead),'ENROLLMENT_FORBIDDEN');
 await reject('a branch reviewer cannot decide another branch request','42501',()=>decide(ids.branchHr,fromB.request_id,'reject',{note:'No'}),'ENROLLMENT_FORBIDDEN');
 await reject('a branch reviewer cannot approve into another branch','42501',
  ()=>decide(ids.branchHr,second.request_id,'approve',{employee:ids.e3,branch:B}),'ENROLLMENT_FORBIDDEN');
 await reject('an outsider cannot read a request photo','42501',async()=>{await as(ids.outsider);await scalar('select api.mobile_enrollment_photo($1)',[first.request_id]);},'ENROLLMENT_FORBIDDEN');
 await as(ids.branchHr);
 check('a reviewer of the branch gets the photo path for a signed URL',
  (await scalar('select api.mobile_enrollment_photo($1)',[first.request_id]))===`employee/${d1.fp}/${duplicate.submission}.jpg`);
 await reject('returning without a note is refused','22023',()=>decide(ids.branchHr,second.request_id,'return'),'ENROLLMENT_NOTE_REQUIRED');
 await reject('a stale version is refused','40001',()=>decide(ids.branchHr,second.request_id,'return',{note:'x',version:99}),'ENROLLMENT_VERSION_CONFLICT');
 const returned=await decide(ids.branchHr,second.request_id,'return',{note:'Please retake the photo in daylight.'});
 check('a reviewer returns a request with a note',returned.status==='returned');
 check('the phone reads the return note',(await status(second.request_id,second.secret)).note==='Please retake the photo in daylight.');
 const resubmitted=await submit(ok.hash,'employee',d2,{name:'Ravi Kumar'});
 check('resubmitting after return updates the same request',
  resubmitted.request_id===second.request_id&&resubmitted.status==='pending'&&resubmitted.submissions===2);
 const rejected=await decide(ids.branchHr,third.request_id,'reject',{note:'Not our employee.'});
 check('a reviewer rejects a request',rejected.status==='rejected'&&(await status(third.request_id,third.secret)).note==='Not our employee.');
 await reject('a decided request cannot be decided again','55000',()=>decide(ids.branchHr,third.request_id,'approve',{employee:ids.e2}),'ENROLLMENT_NOT_PENDING');
 await reject('approval needs a current roster employee of the branch','22023',
  ()=>decide(ids.branchHr,first.request_id,'approve',{employee:ids.e3}),'ENROLLMENT_EMPLOYEE_NOT_CURRENT');
 const approved=await decide(ids.branchHr,first.request_id,'approve',{employee:ids.e1});
 check('a reviewer approves with a roster link and branch',approved.status==='approved'&&approved.employee_id===ids.e1&&
  approved.approved_branch_id===A&&approved.employee_name==='Official Name One');
 await reject('one approved phone per person per app','23505',()=>decide(ids.branchHr,second.request_id,'approve',{employee:ids.e1}),'ENROLLMENT_PERSON_HAS_PHONE');
 await reject('an approved phone cannot submit again','55000',()=>submit(ok.hash,'employee',d1),'ENROLLMENT_DEVICE_APPROVED');
 await root();
 check('decisions are audited with the reviewer',
  (await scalar("select count(*)::int from audit.events where tenant_id=$1 and actor_id=$2 and event_type like 'mobile_enrollment.request_%'",[t,ids.branchHr]))===3);

 // Signed-challenge sign-in and identity ---------------------------------------
 const signIn=async(request)=>{
  await service();
  const begun=await scalar('select api.mobile_enrollment_begin_sign_in($1)',[request]);
  const challenge=await scalar('select api.mobile_enrollment_challenge($1)',[begun.challenge_id]);
  const done=await scalar('select api.mobile_enrollment_complete_sign_in($1)',[begun.challenge_id]);
  return {begun,challenge,done};
 };
 const bind=async(request,done)=>{
  await root();
  const user=randomUUID(),session=randomUUID();
  await db.query("insert into auth.users(id,email,email_confirmed_at,raw_app_meta_data) values($1,$2,now(),$3)",
   [user,done.email,{mobile_enrollment_request_id:request,provisioned_tenant_id:done.tenant_id}]);
  await service();
  const bound=await scalar('select api.mobile_enrollment_bind_identity($1,$2)',[request,user]);
  await root();await db.query('insert into auth.sessions(id,user_id) values($1,$2)',[session,bound.user_id]);
  await service();await scalar('select api.mobile_enrollment_bound_session($1,$2,$3)',[request,bound.user_id,session]);
  return {user:bound.user_id,session,bound};
 };
 const s1=await signIn(first.request_id);
 check('the challenge carries the stored public key for signature verification',s1.challenge.public_key===d1.key&&/^[0-9a-f]{64}$/.test(s1.begun.nonce));
 check('the first sign-in has no identity yet',s1.done.user_id===null&&s1.done.email.endsWith('@enrollment.jentra.invalid'));
 await reject('a consumed challenge cannot be used again','42501',async()=>{await service();await scalar('select api.mobile_enrollment_complete_sign_in($1)',[s1.begun.challenge_id]);},'ENROLLMENT_CHALLENGE_INVALID');
 await reject('a pending request cannot sign in','42501',async()=>{await service();await scalar('select api.mobile_enrollment_begin_sign_in($1)',[second.request_id]);},'ENROLLMENT_SIGN_IN_UNAVAILABLE');
 await root();
 const wrongUser=randomUUID();
 await db.query("insert into auth.users(id,email,email_confirmed_at) values($1,$2,now())",[wrongUser,s1.done.email.replace('device.','other.')]);
 await reject('only the alias user created for this request can be bound','42501',async()=>{await service();await scalar('select api.mobile_enrollment_bind_identity($1,$2)',[first.request_id,wrongUser]);},'ENROLLMENT_IDENTITY_INVALID');
 const id1=await bind(first.request_id,s1.done);
 check('approval creates a passwordless identity bound to the phone',id1.bound.created===true);
 await root();
 check('the session is time-boxed',await scalar("select not_after between now()+interval '11 hours' and now()+interval '13 hours' from auth.sessions where id=$1",[id1.session]));
 check('the identity uses the existing Employee App role at its branch',
  await scalar(`select r.code='people.employee_app' and r.is_system and a.branch_id=$2 from core.memberships m join core.role_assignments a on a.membership_id=m.id
   join core.roles r on r.id=a.role_id where m.user_id=$1`,[id1.user,A]));
 const again=await signIn(first.request_id);
 await service();
 check('a second sign-in reuses the identity',again.done.user_id===id1.user&&
  (await scalar('select api.mobile_enrollment_bind_identity($1,$2)',[first.request_id,randomUUID()])).created===false);
 const subject=async(user,session,permission='people.self.view')=>{await claims(user,'aal1',session);
  return scalar('select employee_self.require_subject($1,$2,$3,$4)',[t,e,A,permission]);};
 check('the existing Employee self-service API resolves the enrolled person',(await subject(id1.user,id1.session))===ids.e1);
 // Runbook B5: an enrolled phone signs in at AAL1. Self-service changes need the app's
 // authenticator step, which upgrades the same Auth session to AAL2.
 const change=async(aal)=>{await claims(id1.user,aal,id1.session);
  return scalar('select employee_self.require_subject($1,$2,$3,$4,true)',[t,e,A,'people.leave.self.manage']);};
 await reject('an enrolled phone needs the authenticator step before a leave request','42501',()=>change('aal1'),'EMPLOYEE_MFA_REQUIRED');
 check('after the authenticator step the same phone session can request leave',(await change('aal2'))===ids.e1);
 await reject('the identity cannot use another branch','42501',async()=>{await claims(id1.user,'aal1',id1.session);await scalar('select people.require_access($1,$2,$3,$4)',[t,e,B,'people.self.view']);},'EMPLOYEE_SELF_SCOPE_DENIED');
 await reject('the identity cannot use staff People permissions','42501',async()=>{await claims(id1.user,'aal1',id1.session);await scalar('select people.require_access($1,$2,$3,$4)',[t,e,A,'people.employees.view']);},'EMPLOYEE_SELF_SCOPE_DENIED');
 await reject('the identity cannot review enrollment','42501',()=>queue(id1.user),'ENROLLMENT_SESSION_REQUIRED');

 // Phone change ----------------------------------------------------------------
 const revoke=async(user,id,reason,extra={})=>{const v=extra.version??await version(id);await as(user);
  return scalar('select api.mobile_enrollment_revoke($1,$2,$3,$4)',[id,reason,v,extra.note??null]);};
 await reject('a branch reviewer cannot revoke a phone of another branch','42501',async()=>{
  await decide(ids.owner,fromB.request_id,'approve',{employee:ids.e3});await revoke(ids.branchHr,fromB.request_id,'exit');},'ENROLLMENT_FORBIDDEN');
 await reject('a revocation needs a known reason','22023',()=>revoke(ids.branchHr,first.request_id,'because'),'ENROLLMENT_REASON_INVALID');
 const revoked=await revoke(ids.branchHr,first.request_id,'phone_change',{note:'New phone.'});
 check('a phone change revokes the device in one action',revoked.status==='revoked'&&revoked.revoked_reason==='phone_change');
 await root();
 check('revocation ends the identity sessions, membership and HR link',
  (await scalar('select count(*)::int from auth.sessions where user_id=$1',[id1.user]))===0&&
  (await scalar('select status from core.memberships where user_id=$1',[id1.user]))==='revoked'&&
  (await scalar("select status from people_private.account_links where user_id=$1",[id1.user]))==='revoked');
 await reject('the revoked identity fails permission checks at once','42501',()=>subject(id1.user,randomUUID()));
 await root();await db.query('insert into auth.sessions(id,user_id) values($1,$2)',[id1.session,id1.user]);
 await reject('even with a session the revoked identity is refused','42501',()=>subject(id1.user,id1.session),'EMPLOYEE_SELF_SCOPE_DENIED');
 await reject('a revoked phone cannot sign in','42501',async()=>{await service();await scalar('select api.mobile_enrollment_begin_sign_in($1)',[first.request_id]);},'ENROLLMENT_SIGN_IN_UNAVAILABLE');
 check('the status shows the revocation to the old phone',(await status(first.request_id,duplicate.secret)).status==='revoked');
 const newPhone=await decide(ids.branchHr,second.request_id,'approve',{employee:ids.e1});
 check('the new phone can be approved for the same person',newPhone.status==='approved');
 const s2=await signIn(second.request_id);
 const id2=await bind(second.request_id,s2.done);
 check('the new phone gets its own identity that resolves the same employee',id2.user!==id1.user&&(await subject(id2.user,id2.session))===ids.e1);

 // Rotation does not affect approved phones ------------------------------------
 await as(ids.owner);
 const rotated=await setLogin('employee','enroll-hr','Rotated-horse-33');
 check('the manager rotates the shared login',rotated.version===2);
 await reject('a ticket from before the rotation is refused','42501',()=>submit(ok.hash,'employee',device()),'ENROLLMENT_TICKET_INVALID');
 check('the old password no longer verifies',(await verify('employee','enroll-hr','Correct-horse-1')).result.result==='invalid');
 check('approved phones still sign in after rotation',(await signIn(second.request_id)).done.user_id===id2.user);
 await root();
 check('rotation is audited without the password',
  (await scalar("select count(*)::int from audit.events where tenant_id=$1 and event_type='mobile_enrollment.login_rotated' and metadata::text !~ 'horse'",[t]))===1);

 // Sales app, exit -----------------------------------------------------------
 await reject('the Sales app approval needs a Sales reviewer','42501',()=>decide(ids.branchHr,sales.request_id,'approve',{employee:ids.e3}),'ENROLLMENT_FORBIDDEN');
 await decide(ids.salesLead,sales.request_id,'approve',{employee:ids.e3});
 const s3=await signIn(sales.request_id);
 const id3=await bind(sales.request_id,s3.done);
 const permitted=async(user,session,code)=>{await as(user,'aal1',session);return scalar('select core.has_permission($1,$2,$3,$4)',[t,code,e,B]);};
 check('the Sales identity is a restricted field rep with the existing rep permissions',
  await permitted(id3.user,id3.session,'sales.field.customers.view')&&await permitted(id3.user,id3.session,'sales.field.orders.submit')&&
  !(await permitted(id3.user,id3.session,'sales.field.enrollment.review'))&&
  await (async()=>{await as(id3.user,'aal1',id3.session);return scalar('select field_sales.restricted($1)',[t]);})());
 await root();
 await db.query("update people.employment_assignments set end_date_exclusive=current_date where employee_id=$1",[ids.e3]);
 await reject('an exit stops new sign-ins at once','42501',async()=>{await service();await scalar('select api.mobile_enrollment_begin_sign_in($1)',[sales.request_id]);},'ENROLLMENT_SIGN_IN_UNAVAILABLE');
 const exited=await revoke(ids.salesLead,sales.request_id,'exit');
 check('an exit revokes the Sales phone in one action',exited.status==='revoked'&&exited.revoked_reason==='exit');
 check('the exited rep fails permission checks at once',!(await permitted(id3.user,randomUUID(),'sales.field.customers.view')));

 // Photo retention -----------------------------------------------------------
 await root();
 await db.query("update mobile_enrollment.requests set decided_at=now()-interval '31 days' where id=$1",[third.request_id]);
 await service();
 const due=await scalar('select api.mobile_enrollment_purge_claim(50)');
 check('rejected photos after 30 days and replaced photos are due for deletion',
  due.includes(`employee/${d3.fp}/${third.submission}.jpg`)&&due.includes(`employee/${d1.fp}/${first.submission}.jpg`)&&
  !due.includes(`employee/${d2.fp}/${resubmitted.submission}.jpg`));
 check('completing the purge clears the paths',(await scalar('select api.mobile_enrollment_purge_complete($1)',[due]))===due.length);
 await root();
 check('the rejected request keeps no photo after the purge',
  await scalar('select photo_path is null and photo_deleted_at is not null from mobile_enrollment.requests where id=$1',[third.request_id]));
 check('every enrollment table forces row-level security',
  await scalar("select bool_and(c.relforcerowsecurity) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='mobile_enrollment' and c.relkind='r'"));
 check('no enrollment function is executable by anon',
  !(await scalar("select bool_or(has_function_privilege('anon',p.oid,'execute')) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='api' and p.proname like 'mobile_enrollment%'")));
}
