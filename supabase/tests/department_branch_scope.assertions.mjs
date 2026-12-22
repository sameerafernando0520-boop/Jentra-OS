import assert from "node:assert/strict";
import { randomUUID } from "node:crypto";
import { timePilotRead } from "./pilot_timings.mjs";

// Phase 2 of docs/development/next-release-plan.md. An organization
// administrator appoints HR managers to branch A and branch B of one company.
// Each sees and decides only their own branch's work, in the existing People
// commands and in the action queue, and every appointment change is audited.
// Needs 20261202090000_department_branch_scope.sql above organization control.
export async function testDepartmentBranchScope(db) {
  const id = new Map();
  const uid = (name) => { if (!id.has(name)) id.set(name, randomUUID()); return id.get(name); };
  const tenant = uid("tenant"), entity = uid("entity"), branchA = uid("branch-a"), branchB = uid("branch-b");
  const admin = uid("admin"), login = "branchmgr" + tenant.slice(0, 8);
  const rollback = new Error("Roll back branch scope fixtures");
  let checks = 0;
  try {
    await db.transaction(async (tx) => {
      const rows = async (sql, args = []) => (await tx.query(sql, args)).rows;
      const scalar = async (sql, args = []) => (await rows(sql, args))[0].value;
      const owner = async () => {
        await tx.exec("reset role");
        await tx.query("select set_config('request.jwt.claims', '', true)");
      };
      const as = async (name) => {
        await tx.exec("reset role");
        await tx.query("select set_config('request.jwt.claims', $1, true)", [JSON.stringify({
          sub: uid(name), role: "authenticated", aal: "aal2", session_id: uid(name + ".session"),
        })]);
        await tx.exec("set local role authenticated");
      };
      const call = (fn, args) => scalar("select api." + fn + "(" + args.map((_, i) => "$" + (i + 1)).join(",") + ") as value", args);
      const rejects = async (fn, expected, message) => {
        await tx.exec("savepoint failed_action");
        await assert.rejects(fn, expected, message);
        await tx.exec("rollback to savepoint failed_action; release savepoint failed_action");
        checks++;
      };
      const equal = (actual, expected, message) => { assert.deepEqual(actual, expected, message); checks++; };
      const ok = (value, message) => { assert.ok(value, message); checks++; };
      const permitted = async (name, code, entityId, branchId) => {
        await as(name);
        return scalar("select core.has_permission($1,$2,$3,$4) as value", [tenant, code, entityId, branchId]);
      };
      const queue = async (name, includeClosed = false) => {
        await as(name);
        return (await call("organization_action_queue", [tenant, includeClosed])).items;
      };
      const seen = (items) => items.map((item) => item.id).sort();
      const at = (days) => new Date(Date.now() + days * 86400000).toISOString();

      // Fixture: one company with branches A and B and HR on the plan.
      for (const [name, fullName] of [["admin", "Owner"], ["hr-b", "HR Branch B"], ["clerk", "Clerk"]]) {
        await tx.query("insert into auth.users(id,email,raw_user_meta_data) values ($1,$2,jsonb_build_object('full_name',$3::text))",
          [uid(name), name + "@branch-scope.fixture.invalid", fullName]);
      }
      // The HR department account, as the organization identity function creates it.
      await tx.query(`insert into auth.users(id,email,email_confirmed_at,raw_app_meta_data) values ($1,$2,now(),
        jsonb_build_object('managed_org_admin',true,'provisioned_tenant_id',$3::text,'department_account','hr'))`,
        [uid("hr-a"), login + "@admin.jentra.invalid", tenant]);
      for (const name of ["admin", "hr-a", "hr-b", "clerk"]) {
        await tx.query("insert into auth.sessions(id,user_id) values ($1,$2)", [uid(name + ".session"), uid(name)]);
      }
      await tx.query("insert into core.tenants(id,name,slug,status,created_by) values ($1,'Branch Scope','branch-scope-fixture','active',$2)", [tenant, admin]);
      await tx.query("insert into core.legal_entities(id,tenant_id,name,code,currency_code,timezone,rounding_scale,created_by) values ($1,$2,'Branch Scope Company','BSCOPE','LKR','Asia/Colombo',2,$3)",
        [entity, tenant, admin]);
      await tx.query("insert into core.branches(id,tenant_id,legal_entity_id,name,code,created_by) values ($1,$3,$4,'Branch A','BSA',$5),($2,$3,$4,'Branch B','BSB',$5)",
        [branchA, branchB, tenant, entity, admin]);
      await tx.query("insert into billing.plans(code,name) values ('branch_scope_fixture','Branch scope fixture')");
      await tx.query("insert into billing.plan_entitlements(plan_code,entitlement_code,enabled) values ('branch_scope_fixture','module.people',true)");
      await tx.query("insert into billing.tenant_subscriptions(tenant_id,plan_code,status,seats,trial_ends_at) values ($1,'branch_scope_fixture','trialing',10,now()+interval '30 days')", [tenant]);
      for (const name of ["admin", "hr-b", "clerk"]) {
        await tx.query("insert into core.memberships(id,tenant_id,user_id,status) values ($1,$2,$3,'active')", [uid(name + ".membership"), tenant, uid(name)]);
      }
      await tx.query("insert into core.roles(id,tenant_id,code,name,is_system,requires_mfa) values ($1,$2,'tenant_owner','Tenant owner',true,false)", [uid("owner.role"), tenant]);
      await tx.query("insert into core.role_permissions(tenant_id,role_id,permission_code) select $1,$2,code from core.permissions", [tenant, uid("owner.role")]);
      await tx.query("insert into core.role_assignments(tenant_id,membership_id,role_id,created_by) values ($1,$2,$3,$4)", [tenant, uid("admin.membership"), uid("owner.role"), admin]);
      const hrA = await scalar("select api.organization_register_department_staff($1,$2,$3,$4,'HR Branch A','hr') as value", [admin, tenant, uid("hr-a"), login]);
      await tx.query("update core.organization_administrator_logins set must_change_password=false, password_changed_at=now()-interval '1 hour' where user_id=$1", [uid("hr-a")]);
      const hrB = uid("hr-b.membership");
      ok(await permitted("hr-a", "people.leave.approve", entity, branchB), "a new department account holds HR in every branch");

      // 1. Only an organization administrator appoints managers.
      await as("hr-b");
      await rejects(() => call("organization_appoint_manager", [tenant, hrB, "hr", null, entity, branchB]),
        { code: "42501", message: "Organization administrator required." },
        "a member cannot appoint a manager");
      await rejects(() => call("organization_manager_appointments", [tenant]),
        { code: "42501", message: "Organization administrator required." }, "a member cannot read appointments");
      await as("admin");
      const options = await call("organization_appointment_options", [tenant]);
      equal(options.members.map((item) => [item.name, item.department]),
        [["Clerk", null], ["HR Branch A", "hr"], ["HR Branch B", null]], "every member but the administrator can be appointed");
      ok(options.roles.some((role) => role.code === "department.hr" && role.department === "hr"), "the HR department role is offered for HR");
      equal(options.companies.map((company) => [company.name, company.branches.map((branch) => branch.name)]),
        [["Branch Scope Company", ["Branch A", "Branch B"]]], "companies are offered with their branches");

      // 2. Appointment by department, company, branch and role.
      const appointA = await call("organization_appoint_manager", [tenant, hrA, "hr", null, entity, branchA]);
      equal([appointA.department, appointA.legal_entity_id, appointA.branch_id, appointA.status, appointA.version],
        ["hr", entity, branchA, "active", 1], "the department account is appointed HR manager of branch A");
      const appointB = await call("organization_appoint_manager", [tenant, hrB, "hr", null, entity, branchB]);
      equal([appointB.branch_id, appointB.status], [branchB, "active"], "an invited member is appointed HR manager of branch B");
      await rejects(() => call("organization_appoint_manager", [tenant, hrB, "hr", null, entity, branchA]),
        { code: "23505", message: "APPOINTMENT_EXISTS" }, "a member has one active appointment per department");
      await rejects(() => call("organization_appoint_manager", [tenant, uid("admin.membership"), "hr", null, entity, branchA]),
        { code: "22023", message: "APPOINTMENT_MEMBER_INVALID" }, "an organization administrator is not appointed");
      await rejects(() => call("organization_appoint_manager", [tenant, hrA, "sales", null, entity, branchA]),
        { code: "22023", message: "APPOINTMENT_MEMBER_INVALID" }, "an HR department account is not appointed to Sales");
      await rejects(() => call("organization_appoint_manager", [tenant, uid("clerk.membership"), "hr", null, null, branchA]),
        { code: "22023", message: "APPOINTMENT_SCOPE_INVALID" }, "a branch needs its company");
      await rejects(() => call("organization_appoint_manager", [tenant, uid("clerk.membership"), "hr", uid("owner.role"), entity, branchA]),
        { code: "22023", message: "APPOINTMENT_ROLE_INVALID" }, "the owner role is never appointed");
      await rejects(() => call("organization_appoint_manager", [tenant, uid("clerk.membership"), "payroll", null, entity, branchA]),
        { code: "22023", message: "APPOINTMENT_DEPARTMENT_INVALID" }, "only known departments");
      await owner();
      equal((await rows("select legal_entity_id, branch_id from core.role_assignments where membership_id=$1", [hrA]))
        .map((row) => [row.legal_entity_id, row.branch_id]), [[entity, branchA]], "the tenant-wide department role was replaced");

      // 3. Each manager holds HR only in their branch.
      equal(await permitted("hr-a", "people.leave.approve", entity, branchA), true, "the branch A manager decides branch A leave");
      equal(await permitted("hr-a", "people.leave.approve", entity, branchB), false, "but not branch B leave");
      equal(await permitted("hr-a", "people.leave.approve", null, null), false, "nor tenant-wide");
      equal(await permitted("hr-b", "people.leave.approve", entity, branchB), true, "the branch B manager decides branch B leave");
      equal(await permitted("hr-b", "people.leave.approve", entity, branchA), false, "but not branch A leave");

      // 4. The existing People commands follow the appointment.
      const hire = async (name, key, branchId) => {
        await as(name);
        return scalar(
          "select api.people_employee_command($1,$2,$3,$4,$4,now(),jsonb_build_object('action','create','id',$5::uuid,'code',$6::text," +
          "'display_name',$6::text,'work_email',null,'start_date',current_date-10,'job_title','Fixture role','employment_type','permanent'),0) is not null as value",
          [tenant, entity, branchId, uid(key + ".command"), uid(key), key.replaceAll("-", "").toUpperCase()]);
      };
      equal(await hire("hr-a", "emp-a", branchA), true, "the branch A manager adds a branch A employee");
      await rejects(() => hire("hr-a", "emp-x", branchB), { code: "42501", message: /^Permission denied/ }, "the branch A manager cannot add a branch B employee");
      equal(await hire("hr-b", "emp-b", branchB), true, "the branch B manager adds a branch B employee");
      await as("hr-a");
      const directoryA = JSON.stringify(await scalar("select api.people_employee_directory($1,$2,$3) as value", [tenant, entity, branchA]));
      ok(directoryA.includes(uid("emp-a")) && !directoryA.includes(uid("emp-b")), "the branch A manager lists branch A employees only");
      await rejects(() => scalar("select api.people_employee_directory($1,$2,$3) as value", [tenant, entity, branchB]), { code: "42501", message: /^Permission denied/ },
        "the branch A manager cannot list branch B employees");

      // 5. One action queue: tasks, a profile review, leave and workflow approvals.
      await as("admin");
      const taskA = await call("organization_create_work_item", [tenant, "hr", "Check branch A rosters", null, entity, branchA, hrA, at(2)]);
      const taskB = await call("organization_create_work_item", [tenant, "hr", "Check branch B rosters", null, entity, branchB, null, at(-1)]);
      const taskCompany = await call("organization_create_work_item", [tenant, "hr", "Company handbook", null, entity, null, null, null]);
      await rejects(() => call("organization_create_work_item", [tenant, "hr", "Bad assignee", null, entity, branchA, hrB, null]),
        { code: "22023", message: "WORK_ITEM_ASSIGNEE_INVALID" }, "work is assigned only to someone who can do it");
      await owner();
      const review = await scalar("select core.organization_open_work_item($1,'hr','profile_review','Profile review',$2,$3,'people.enrollment_request',$4,$5,$6) as value",
        [tenant, entity, branchA, uid("enrollment-a"), at(2), admin]);
      equal(await scalar("select core.organization_open_work_item($1,'hr','profile_review','Profile review',$2,$3,'people.enrollment_request',$4,null,$5) as value",
        [tenant, entity, branchA, uid("enrollment-a"), admin]), review, "a source record has one open item");
      // Submitted leave rows straight into the table: the leave ledger's own
      // suites cover how leave is requested, this checks only the queue.
      await tx.exec("set local session_replication_role = replica");
      for (const [key, branchId, employee, start] of [["leave-a", branchA, "emp-a", at(3)], ["leave-b", branchB, "emp-b", at(-1)]]) {
        await tx.query(
          "insert into people.leave_requests(id,tenant_id,legal_entity_id,branch_id,employee_id,policy_id,policy_version_id,calendar_version_id," +
          "start_local,start_offset_seconds,end_local,end_offset_seconds,start_utc,end_utc,charge_seconds,status,reason,created_by) values " +
          "($1,$2,$3,$4,$5,$6,$7,$8,($9::timestamptz at time zone 'Asia/Colombo'),19800,(($9::timestamptz+interval '8 hours') at time zone 'Asia/Colombo'),19800," +
          "$9::timestamptz,$9::timestamptz+interval '8 hours',28800,'submitted','Fixture leave',$10)",
          [uid(key), tenant, entity, branchId, uid(employee), uid("policy"), uid("policy.v1"), uid("calendar"), start, admin]);
      }
      await tx.exec("set local session_replication_role = origin");
      await tx.query("insert into workflow.approval_requests(id,tenant_id,legal_entity_id,branch_id,document_type,document_id,status,submitted_by,assigned_to) " +
        "values ($1,$3,$4,$5,'purchase_order',$6,'submitted',$8,$9),($2,$3,$4,$7,'purchase_order',$10,'submitted',$8,$11)",
        [uid("approval-a"), uid("approval-b"), tenant, entity, branchA, uid("po-a"), branchB, admin, uid("hr-a"), uid("po-b"), uid("hr-b")]);

      const queueA = await queue("hr-a");
      equal(seen(queueA), [taskA.id, review, uid("leave-a"), uid("approval-a")].sort(), "the branch A manager sees only branch A work");
      ok(!JSON.stringify(queueA).includes(branchB), "nothing from branch B reaches the branch A manager");
      const itemA = queueA.find((item) => item.id === taskA.id);
      equal([itemA.branch_name, itemA.assignee_name, itemA.assigned_to_me, itemA.decide_in, itemA.overdue],
        ["Branch A", "HR Branch A", true, "queue", false], "a task shows its branch, assignee and that the queue decides it");
      equal(queueA.filter((item) => item.id !== taskA.id).map((item) => item.decide_in), ["source", "source", "source"],
        "reviews and approvals are decided in their own workspaces");
      equal(queueA.find((item) => item.id === uid("approval-a")).department, "procurement", "a workflow approval names its department");
      const queueB = await queue("hr-b");
      equal(seen(queueB), [taskB.id, uid("leave-b"), uid("approval-b")].sort(), "the branch B manager sees only branch B work");
      equal(queueB.slice(0, 2).map((item) => item.overdue), [true, true], "overdue work comes first");
      equal(queueB.filter((item) => item.overdue).map((item) => item.id).sort(), [taskB.id, uid("leave-b")].sort(),
        "past-due tasks and leave that has started are overdue");
      const queueAdmin = seen(await queue("admin"));
      ok([taskA.id, taskB.id, taskCompany.id, review].every((item) => queueAdmin.includes(item)),
        "the organization administrator sees every work item, including company-wide work");

      // 6. A branch A manager cannot decide or reassign branch B work.
      await as("hr-a");
      await rejects(() => call("organization_decide_work_item", [tenant, taskB.id, 1, "done", null]),
        { code: "42501", message: "WORK_ITEM_ACCESS_DENIED" }, "the branch A manager cannot decide branch B work");
      await rejects(() => call("organization_assign_work_item", [tenant, taskB.id, 1, hrA, null]),
        { code: "42501", message: "WORK_ITEM_ACCESS_DENIED" }, "the branch A manager cannot take branch B work");
      await rejects(() => call("organization_decide_work_item", [tenant, uid("missing"), 1, "done", null]),
        { code: "42501", message: "WORK_ITEM_ACCESS_DENIED" }, "a missing item gives the same answer");
      await rejects(() => call("organization_decide_work_item", [tenant, taskCompany.id, 1, "done", null]),
        { code: "42501", message: "WORK_ITEM_ACCESS_DENIED" }, "company-wide work stays with company-wide managers");
      await rejects(() => call("organization_create_work_item", [tenant, "hr", "Branch B task", null, entity, branchB, null, null]),
        { code: "42501", message: "WORK_ITEM_ACCESS_DENIED" }, "the branch A manager cannot open branch B work");
      await rejects(() => call("organization_decide_work_item", [tenant, review, 1, "done", null]),
        { code: "42501", message: "WORK_ITEM_DECIDED_AT_SOURCE" }, "a profile review is decided by its own command");
      await rejects(() => scalar("select core.organization_open_work_item($1,'hr','approval','Forged',$2,$3,'people.leave_request',$4,null,$5) as value",
        [tenant, entity, branchA, uid("forged"), uid("hr-a")]), { code: "42501", message: /permission denied for function/ }, "clients cannot open source items");
      const started = await call("organization_decide_work_item", [tenant, taskA.id, 1, "in_progress", null]);
      equal([started.status, started.version], ["in_progress", 2], "the branch A manager starts branch A work");
      await rejects(() => call("organization_decide_work_item", [tenant, taskA.id, 1, "done", null]),
        { code: "40001", message: "WORK_ITEM_VERSION_CONFLICT" }, "a stale version is refused");
      const done = await call("organization_decide_work_item", [tenant, taskA.id, 2, "done", "Rosters checked"]);
      equal([done.status, done.outcome_note, done.version], ["done", "Rosters checked", 3], "and closes it with a note");
      ok(!seen(await queue("hr-a")).includes(taskA.id) && seen(await queue("hr-a", true)).includes(taskA.id),
        "done work leaves the open queue and stays in the full list");
      const scheduled = await call("organization_assign_work_item", [tenant, review, 1, hrA, at(1)]);
      equal([scheduled.assignee_membership_id, scheduled.version], [hrA, 2], "a profile review gets an assignee and a due date");
      await owner();
      equal(await scalar("select core.organization_close_work_item($1,'people.enrollment_request',$2,'done',$3) as value",
        [tenant, uid("enrollment-a"), uid("hr-a")]), true, "the source command closes its review");
      ok(!seen(await queue("hr-a")).includes(review), "a closed review leaves the queue");

      // 7. An appointment stays the only source of its module's access.
      await owner();
      await rejects(() => tx.query("insert into core.role_assignments(tenant_id,membership_id,role_id,created_by) " +
        "select $1,$2,id,$3 from core.roles where tenant_id=$1 and code='department.hr'", [tenant, hrA, admin]),
        { code: "42501", message: "APPOINTMENT_SCOPE_PROTECTED" }, "no second, tenant-wide HR grant for an appointed manager");
      const inventory = await scalar("select min(code) as value from core.permissions where module='inventory'");
      await rejects(() => tx.query("insert into core.role_permissions(tenant_id,role_id,permission_code) " +
        "select $1,id,$2 from core.roles where tenant_id=$1 and code='department.hr'", [tenant, inventory]),
        { code: "42501", message: "APPOINTMENT_ROLE_PROTECTED" }, "an appointed role keeps only its department's permissions");
      await tx.query("insert into core.roles(id,tenant_id,code,name,requires_mfa) values ($1,$3,'fixture.office','Office',false),($2,$3,'fixture.mixed','Mixed',false)",
        [uid("office.role"), uid("mixed.role"), tenant]);
      await tx.query("insert into core.role_permissions(tenant_id,role_id,permission_code) values ($1,$2,$4),($1,$3,$4),($1,$3,'people.view')",
        [tenant, uid("office.role"), uid("mixed.role"), inventory]);
      await tx.query("insert into core.role_assignments(tenant_id,membership_id,role_id,created_by) values ($1,$2,$3,$5),($1,$4,$6,$5)",
        [tenant, hrB, uid("office.role"), uid("clerk.membership"), admin, uid("mixed.role")]);
      await rejects(() => tx.query("insert into core.role_permissions(tenant_id,role_id,permission_code) values ($1,$2,'people.leave.approve')",
        [tenant, uid("office.role")]), { code: "42501", message: "APPOINTMENT_ROLE_PROTECTED" },
        "an appointed manager's other roles cannot gain HR permissions");
      await rejects(async () => {
        await tx.query("delete from core.role_assignments where id=(select assignment_id from core.organization_manager_appointments where id=$1)", [appointA.id]);
        await tx.exec("set constraints core.organization_manager_appointments_assignment_fkey immediate");
      }, { code: "23503" }, "an appointment's grant goes only by changing or revoking the appointment");
      await tx.exec("set constraints core.organization_manager_appointments_assignment_fkey deferred");
      await as("admin");
      await rejects(() => call("organization_appoint_manager", [tenant, uid("clerk.membership"), "hr", null, entity, branchA]),
        { code: "22023", message: "APPOINTMENT_ACCESS_CONFLICT" }, "a role mixing HR with other work is removed first");

      // 8. Change: move the branch A manager to branch B with a narrower role.
      await rejects(() => call("organization_change_appointment", [tenant, appointA.id, 1, null, entity, branchA]),
        { code: "22023", message: "APPOINTMENT_UNCHANGED" }, "a change must change something");
      await owner();
      await tx.query("insert into core.roles(id,tenant_id,code,name,requires_mfa) values ($1,$2,'fixture.hr-officer','HR officer',false)", [uid("officer.role"), tenant]);
      await tx.query("insert into core.role_permissions(tenant_id,role_id,permission_code) values ($1,$2,'people.view'),($1,$2,'people.employees.view'),($1,$2,'people.queue.work')",
        [tenant, uid("officer.role")]);
      await as("admin");
      const moved = await call("organization_change_appointment", [tenant, appointA.id, 1, uid("officer.role"), entity, branchB]);
      equal([moved.role_id, moved.branch_id, moved.version], [uid("officer.role"), branchB, 2], "the appointment moves to branch B as HR officer");
      await rejects(() => call("organization_change_appointment", [tenant, appointA.id, 1, null, entity, branchA]),
        { code: "40001", message: "APPOINTMENT_VERSION_CONFLICT" }, "a stale appointment version is refused");
      equal(await permitted("hr-a", "people.view", entity, branchB), true, "the moved manager works in branch B");
      equal(await permitted("hr-a", "people.view", entity, branchA), false, "and no longer in branch A");
      equal(await permitted("hr-a", "people.leave.approve", entity, branchB), false, "with only the HR officer permissions");
      const queueMoved = seen(await queue("hr-a"));
      ok(queueMoved.includes(taskB.id) && !queueMoved.includes(uid("leave-a")) && !queueMoved.includes(uid("leave-b")),
        "the queue follows the new branch and role");

      // 9. Revoke.
      await as("admin");
      const revoked = await call("organization_revoke_appointment", [tenant, appointA.id, 2]);
      equal([revoked.status, revoked.version], ["revoked", 3], "the appointment is revoked");
      await rejects(() => call("organization_revoke_appointment", [tenant, appointA.id, 3]),
        { code: "22023", message: "APPOINTMENT_REVOKED" }, "a revoked appointment cannot change again");
      equal(await permitted("hr-a", "people.view", entity, branchB), false, "revoking removes the department access");
      ok((await queue("hr-a")).every((item) => item.department !== "hr"), "a revoked manager has no HR work in the queue");
      await owner();
      equal(await scalar("select count(*)::integer as value from core.role_assignments where membership_id=$1", [hrA]), 0,
        "the revoked manager keeps no role assignment");

      // 10. Audit trail.
      await as("admin");
      const history = (await call("organization_manager_appointments", [tenant])).find((item) => item.id === appointA.id).history;
      equal(history.map((event) => event.event_type), ["organization.manager_appointed",
        "organization.manager_appointment_changed", "organization.manager_appointment_revoked"], "each step is in the history");
      equal(history[0].before.removed_assignments.map((grant) => [grant.legal_entity_id, grant.branch_id]), [[null, null]],
        "the appointment records the tenant-wide grant it replaced");
      equal([history[1].before.branch_id, history[1].after.branch_id, history[1].after.role_id], [branchA, branchB, uid("officer.role")],
        "the change records the old and new scope");
      equal([history[2].before.status, history[2].after.status], ["active", "revoked"], "the revocation records the status");
      await owner();
      equal((await rows("select actor_id, branch_id from audit.events where aggregate_type='manager_appointment' and aggregate_id=$1 " +
        "order by occurred_at, id", [appointA.id])).map((row) => [row.actor_id, row.branch_id]),
        [[admin, branchA], [admin, branchB], [admin, branchB]], "audit events name the administrator and the branch");

      // 11. Extend an existing branch grant to a selected company, without
      // turning either one into a group grant. Both companies have a Branch A.
      const other = uid("services"), serviceA = uid("services-a"), serviceB = uid("services-b");
      await tx.query("insert into core.legal_entities(id,tenant_id,name,code,currency_code,timezone,rounding_scale,created_by) values ($1,$2,'Demo Services','SERV','LKR','Asia/Colombo',2,$3)",
        [other, tenant, admin]);
      await tx.query("insert into core.branches(id,tenant_id,legal_entity_id,name,code,created_by) values ($1,$3,$4,'Branch A','SERVA',$5),($2,$3,$4,'Branch B','SERVB',$5)",
        [serviceA, serviceB, tenant, other, admin]);
      const location = (legal_entity_id, branch_id) => ({ legal_entity_id, branch_id });
      const first = location(entity, branchA), second = location(other, serviceA), company = location(other, null);
      const save = (locations, current, revoke = false, role = null) => call("organization_save_manager_locations",
        [tenant, hrA, "hr", JSON.stringify(locations), role, current?.id ?? null, current?.version ?? null, revoke]);
      await as("hr-a");
      await rejects(() => save([first, second]), { code: "42501" }, "a manager cannot grant more locations");
      await rejects(() => rows("select * from core.organization_manager_locations"), { code: "42501" }, "no direct location grants");
      await as("admin");
      for (const scopes of [[first, first], [second, company], [first, location(null, null)]]) {
        await rejects(() => save(scopes), { message: "APPOINTMENT_SCOPE_OVERLAP" }, "overlapping selections are rejected");
      }
      for (const scopes of [[], [{}], [{ legal_entity_id: entity }], [first, location(other, branchA)],
        [first, location(uid("outside"), null)]]) {
        await rejects(() => save(scopes), { message: "APPOINTMENT_SCOPE_INVALID" }, "missing or invalid scopes cannot widen access");
      }
      const single = await call("organization_appoint_manager", [tenant, hrA, "hr", null, entity, branchA]);
      equal(single.locations.length, 1, "legacy appointments expose exactly their original scope");
      const multi = await save([first, company], single);
      equal(multi.locations.map(l => [l.company_name, l.branch_name]),
        [["Branch Scope Company", "Branch A"], ["Demo Services", null]], "company-wide and single-branch labels are unambiguous");
      await rejects(() => save([company, first], multi), { message: "APPOINTMENT_UNCHANGED" }, "reordering is not a grant change");
      await rejects(() => save([first, second], single), { message: "APPOINTMENT_VERSION_CONFLICT" }, "a stale change is rejected");
      await rejects(() => call("organization_change_appointment", [tenant, multi.id, multi.version, null, other, serviceA]),
        { message: "APPOINTMENT_MULTIPLE_LOCATIONS" }, "a single-scope editor cannot overwrite multiple grants");
      await rejects(() => call("organization_revoke_appointment", [tenant, multi.id, multi.version]),
        { message: "APPOINTMENT_MULTIPLE_LOCATIONS" }, "a legacy client cannot revoke unseen locations");
      equal(await permitted("hr-a", "people.leave.approve", entity, branchB), false, "the first grant is still branch-only");
      equal(await permitted("hr-a", "people.leave.approve", other, serviceB), true, "the second grant is company-wide");
      equal(await permitted("hr-a", "people.leave.approve", null, null), false, "many grants never become a group grant");
      await owner();
      await rejects(() => tx.query("update core.role_assignments set legal_entity_id=null where membership_id=$1 and legal_entity_id=$2", [hrA, other]),
        { message: "APPOINTMENT_SCOPE_PROTECTED" }, "additional scoped grants cannot be widened directly");
      await as("admin");
      const branches = await save([first, second], multi);
      equal(await permitted("hr-a", "people.leave.approve", other, serviceA), true, "a selected branch in another company works");
      equal(await permitted("hr-a", "people.leave.approve", other, serviceB), false, "its sibling is invisible after narrowing");
      await as("admin");
      const serviceTask = await call("organization_create_work_item", [tenant, "hr", "Review service roster", null, other, serviceA, hrA, at(-3)]);
      const page = (size, after = null, item = null, source = null, e = entity, b = branchA) =>
        call("organization_action_queue_page", [tenant, false, size, after && JSON.stringify(after), e, b, item, source]);
      await as("hr-a");
      const detail = await page(1, null, serviceTask.id, "work_item");
      equal(detail.items.map(row => [row.company_name, row.branch_name]), [["Demo Services", "Branch A"]], "queue shows the company and branch");
      const filtered = (company, branch, kind, department) => call("organization_action_queue_page",
        [tenant,false,25,null,company,branch,null,null,true,kind,department]);
      equal((await filtered(other,serviceA,"task","hr")).items.map(row=>row.id), [serviceTask.id], "server filters before pagination");
      equal((await filtered(other,serviceA,"approval","hr")).items, [], "filter excludes tasks from approvals");
      await rejects(() => filtered(other,serviceA,"unknown","hr"), { message:"WORK_QUEUE_PAGE_INVALID" }, "invalid task filter");
      const top = await page(1);
      ok(top.next_cursor, "a first page has a continuation");
      await owner();
      const unchanged = await scalar("select id as value from core.role_assignments where membership_id=$1 and branch_id=$2", [hrA, serviceA]);
      await as("admin");
      const reduced = await save([second], branches);
      await owner();
      equal(await scalar("select id as value from core.role_assignments where membership_id=$1", [hrA]), unchanged, "removing the original scope preserves the other assignment");
      equal(await permitted("hr-a", "people.leave.approve", entity, branchA), false, "the original branch can be removed independently");
      equal((await page(10, top.next_cursor)).items.length, 0, "later pages recheck revoked access including assigned workflow approvals");
      equal((await page(1, null, uid("leave-a"), "leave_request")).items.length, 0, "an old source link needs current access");

      // 12. More than the old 500-row ceiling, with tied dates and no due
      // dates. Closing the first result must not shift later results.
      await owner();
      await tx.query("insert into core.organization_work_items(tenant_id,department_code,kind,title,legal_entity_id,branch_id,created_by,updated_by,created_at) " +
        "select $1,'hr','task','Roster '||i,$2,$3,$4,$4,now() from generate_series(1,501) i", [tenant, other, serviceA, admin]);
      await as("hr-a");
      await rejects(() => page(501), { message: "WORK_QUEUE_PAGE_INVALID" }, "bounded pages");
      await rejects(() => page(1, {}), { message: "WORK_QUEUE_PAGE_INVALID" }, "partial cursors rejected");
      const p1 = await page(250);
      await call("organization_decide_work_item", [tenant, serviceTask.id, 1, "done", null]);
      const p2 = await page(250, p1.next_cursor);
      const p3 = await page(250, p2.next_cursor);
      equal([p1.items.length, p2.items.length, p3.items.length, p3.next_cursor], [250, 250, 2, null], "all pages reachable");
      equal(new Set(seen([...p1.items, ...p2.items, ...p3.items])).size, 502, "no duplicate or skipped tasks after closing one");
      await owner();
      await tx.query("insert into core.organization_work_items(tenant_id,department_code,kind,title,legal_entity_id,branch_id,created_by,updated_by) " +
        "select $1,'hr','task','Roster overflow '||i,$2,$3,$4,$4 from generate_series(1,500) i", [tenant,other,serviceA,admin]);
      await as("hr-a");
      const large1=await page(500), large2=await page(500,large1.next_cursor), large3=await page(500,large2.next_cursor);
      equal([large1.items.length,large2.items.length,large3.items.length,large3.next_cursor], [500,500,1,null], "1001 live tasks");
      equal(new Set(seen([...large1.items,...large2.items,...large3.items])).size,1001,"entire queue across both overflow pages");
      // Match the desktop page size and active branch. The two existing
      // cursors skip exactly 500 and 1,000 rows without extra setup reads.
      const readQueue = (cursor) => page(25, cursor, null, null, other, serviceA);
      await timePilotRead("queue.1001.first", () => readQueue(null));
      await timePilotRead("queue.1001.middle", () => readQueue(large1.next_cursor));
      await timePilotRead("queue.1001.last", () => readQueue(large2.next_cursor));
      await timePilotRead("queue.1001.filtered", () => filtered(other, serviceA, "task", "hr"));
      await as("admin");
      const restored = await save([first, second], reduced);
      const dropped = await save([], restored, true);
      equal([dropped.status, dropped.locations.length], ["revoked", 0], "full revocation is explicit");
      const events = (await call("organization_manager_appointments", [tenant])).find(a => a.id === single.id).history;
      equal(events.map(ev => ev.after.locations.length), [1, 2, 2, 1, 2, 0], "one complete audited scope change per request");
      equal(events.at(-1).before.locations.length, 2, "the revoked locations remain in audit history");
      await owner();
      equal(await scalar("select count(*)::integer as value from core.role_assignments where membership_id=$1", [hrA]), 0, "revocation leaves no grant");
      await tx.exec("set constraints all immediate");
      throw rollback;
    });
  } catch (error) {
    if (error !== rollback) throw error;
  }
  console.log("Department branch scope passed " + checks + " appointment, branch access, action queue and audit assertions.");
  return checks;
}
