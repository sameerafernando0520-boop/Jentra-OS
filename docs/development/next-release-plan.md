# Jentra OS next release plan

Refined on 1 December 2026 from the owner's Sinhala plan (`PLAN.md`). Checked against branch
`codex/Idendtify.this.system` (identical to `origin/assurance/a1-engagement-core` at `081a681e`)
and, read-only, against the hosted Supabase project `xpdoufauvrbdmxgngetv`.

## 1. Target flow

Organization Admin → appoints department managers → manager sets the department's shared mobile
login → each person submits a name and photo → manager approves the profile and the phone →
assigned work opens.

- **Jentra Employee:** the HR manager gives every employee the same HR username and password.
  After HR links the submission to the right employee record and approves the phone, the profile
  and HR services open.
- **Jentra Sales:** the Sales manager gives assigned reps the same Sales username and password.
  After the manager confirms profile, phone, branch and customers, the assigned Sales work opens.
- The shared login only starts enrollment. A person is identified by the approved profile and phone.

## 2. Plan check

| Original statement | Finding on 1 December 2026 | Change |
|---|---|---|
| Subscription application, bank confirmation, renewal and credential delivery exist only in `2ae636cc`; the checkout has manual activation | Outdated. `2ae636cc` is merged into this branch. Orders move `awaiting_payment` → `under_review` → `paid` or `payment_rejected`; the buyer submits a bank reference, the operator reviews it, and renewal and handover reissue exist. Both candidates and the `subscription-handover` function were installed on the hosted project on 18 November. J Panel screens: `subscription_control.dart`, `subscription_checkout_screen.dart`. | Phase 1 verifies and releases instead of building. |
| `20261105102000_organization_identity` has different SQL in `db3983c0` and `2ae636cc`; check production | The older SQL exists only on stale local `main` (`db3983c0`). The hosted project runs the default-branch SQL (Field Sales permission scope present). All 31 migrations installed on 18 November match the repository candidates byte for byte ([record](../verification/dev-install-20261118/installation-record.json)). | No corrective migration. Align `supabase/migrations/` (Phase 0). |
| Read the production database | There is one Jentra project, the development project with synthetic tenants. No production project exists. | Create production for the first release (Phase 6). |
| Sales and Field Sales source is on another branch; the hosted Sales app was in preview | Outdated. `apps/jentra_sales` on this branch has Field Sales visits and customer and delivery confirmation, and the Field Sales backend through reps and visits is installed on the hosted project. | Repeat the hosted Sales check against the installed backend (Phase 1). |
| Department accounts grant broad permissions | Confirmed: a department role receives every permission of its module, with no branch scope (`20261106090000_organization_department_accounts.sql`). | Phase 2. |
| The Employee app signs in with a personal work email and keeps the photo on the phone | Confirmed (`apps/jentra_employee/README.md`, 0.5.0+9). | Phases 3 and 4. |
| Opening AR/AP import is in `346ce29d` | Confirmed not merged (`origin/codex/company-handover-candidate-20261111`, 80 files in `674e4cce`). A dry-run merge into this branch has no conflicts. | Merge in Phase 0. |

## 3. Additions

1. **The shared login is an enrollment key, not an account.** An edge function checks it against a
   bcrypt hash. It never creates a session or opens data. Failed attempts lock it for a period. The
   manager or an authorized Admin rotates it, and must after a staff exit. Rotation does not affect
   approved phones. Every submission is audited with device and time.
2. **Each request is bound to its phone.** The app creates a non-exportable Android Keystore key
   before the first submission and sends the public key with it. The server returns a request
   secret, so only that phone can read the request status. Approval binds the key; sign-in is a
   signed challenge that the server exchanges for a short session (`auth.admin.generateLink` and
   `verifyOtp`).
3. **One identity per person per app, on existing roles.** Approval creates a passwordless app
   identity linked to the employee record (Employee app) or rep (Sales app) with the existing
   self-service or field-rep role, so the current Employee and Field Sales APIs and permission
   checks work unchanged.
4. **Matching and duplicates.** An optional employee number or mobile number helps the manager pick
   the roster record. A record has at most one approved phone per app. Resubmitting after "returned"
   updates the same request.
5. **Revocation in one action.** Phone change, branch change, exit or rejection marks the device
   revoked. Permission checks fail at once and the identity's sessions end, so it cannot refresh.
6. **Photo privacy (Personal Data Protection Act, No. 9 of 2022).** Purpose notice on the submission
   screen, private bucket, short-lived signed URLs for reviewers only, returned and rejected photos
   deleted after 30 days.
7. **Branch scope before the pilot.** The pilot uses two branches, so a branch manager sees and
   decides only that branch's requests.
8. **Release discipline.** Every hosted install gets a record like the one above; nothing is pushed
   from local `main`; the release commit binds CI, installers, APKs, migration rehearsal and backup
   restore (original section 5).

## 4. Build order

### Phase 0 — Release baseline

- [x] Read installed versions and hashes on the hosted project.
- [x] Record the 18 November install.
- [x] Copy the 31 installed candidates into `supabase/migrations/` under their installed versions
  and move their CI runners to installed-state checks, as the assurance install did (`1bed18ad`).
- [x] Merge `346ce29d` (opening AR/AP import, accounting cutover rehearsal).
- [x] Correct stale "not installed" notes (Employee README, `supabase/config.toml` expense functions).
- [ ] Owner: retire local `main` (`db3983c0`) and never run database commands from it.
- [ ] Owner: install `20261201120000_identity_tables_force_rls.sql` on the development project (no
  behaviour change; the tables' owner bypasses RLS), copy it into `supabase/migrations/`, then drop
  the four-table exceptions in the wave 4 and wave 5 security suites.

Done when CI is green and `supabase migration list` against the hosted project shows no unknown
versions.

### Phase 1 — Subscription to Admin handover (verify)

- J Panel operator walkthrough on the hosted project: order → buyer email verification → bank
  reference → review (match, mismatch held for review, reject) → activation → first Admin
  credentials → reissue after a failed delivery → renewal.
- Repeat the hosted Employee and Sales checks against the installed backend.
- Build only the gaps the walkthrough shows.

- [x] Readiness check of the hosted project, gap table and owner walkthrough:
  [README](../verification/phase1-handover-20261201/README.md),
  [evidence](../verification/phase1-handover-20261201/readiness-20261201.json). Finding: checkout is off, no bank
  or priced plan, and no scheduler for `subscription-handover`; the project holds no tenants.
- [ ] Owner: privileged setup (secrets, scheduler, `enabled = true`), then walkthrough steps 1–16.
- [ ] Owner: Employee and Field Sales checks E1–E6 and F1–F5.
- [ ] Decide the mismatch hold (G8) and operator requeue (G14); build only what the walkthrough shows.

Done when each walkthrough has an evidence record.

### Phase 2 — Organization Admin panel

- [x] Company & access: appoint managers by department, company, branch and role; department roles
  get an optional branch scope (candidate `20261202090000_department_branch_scope.sql`).
- [x] Action queues: assignee, due date and status, with profile reviews, overdue work and approvals
  in one place (`api.organization_action_queue`; Phase 3 opens profile reviews through
  `core.organization_open_work_item`).
- [x] Finance and sensitive HR decisions keep their existing independent approvals.
- [x] Desktop: Managers section (Company & access, Department accounts) and Assigned work panel
  (command centre), behind `JENTRA_ORGANIZATION_CONTROL_CANDIDATE`.
- [ ] Owner: install the candidate on the development project and copy it into
  `supabase/migrations/` (installing is a separate decision).

Done when a test shows that an HR manager of branch A cannot see or decide branch B work.
`supabase/tests/department_branch_scope.test.mjs` shows it (72 assertions, also run by the
combined install test).

**Design note (1 December 2026).** Findings in the installed SQL:

- `core.has_permission(tenant, permission, company, branch)` already honours the company and
  branch on `core.role_assignments`: a scoped assignment matches only a check for that company and
  branch, never a tenant-wide check.
- People commands (`people.require_access` → `core.wave3_require_scope`) and the Sales, Inventory
  and Procurement documents pass the record's company and branch, so they already open only inside
  a scoped assignment. A command that checks tenant-wide refuses a branch-scoped manager.
- `api.organization_register_department_staff` gives a department account `department.<code>`
  (every permission of the module) tenant-wide. Company & access cannot place that role (privileged
  permissions without MFA), and named HR Manager identities are held to whole companies by
  `people_private.protect_managed_staff_roles`.
- `core.list_capabilities` ignores scope, so menus may show a screen whose rows the server filters.

Candidate `20261202090000_department_branch_scope.sql`:

1. **Appointment.** `core.organization_manager_appointments` records member, department, role,
   company, optional branch, status and version, and owns exactly one scoped
   `core.role_assignments` row. The role is the department role or a custom role whose permissions
   all belong to the department's module. Organization administrators create, change and revoke;
   each writes `audit.events` with the before and after scope.
2. **One source of a module's access.** Appointing removes the member's other roles of that module
   (for example the department account's tenant-wide `department.hr`); a role that mixes modules
   must be removed first. While the appointment is active, triggers refuse any other grant of that
   module's permissions to the member and keep the appointment's role inside the module.
3. **Action queue.** `core.organization_work_items` holds department, company, branch, kind (task,
   profile review, approval), assignee, due date, status and version. `api.organization_action_queue`
   shows the caller's work items, submitted leave requests (`people.leave.approve` at that branch)
   and workflow approvals (assigned to the caller, or `workflow.approvals.decide` at that scope);
   overdue means past due and still open. A new `<module>.queue.work` permission per department
   module, added to department and owner roles, opens work items at their scope.
4. **Independent approvals stay.** The queue decides only its own tasks. Profile reviews (Phase 3)
   and approvals close through their source commands, so Finance and sensitive HR decisions keep
   their own approval, MFA and segregation checks.
5. **Out of scope.** Named HR Manager identities stay company-wide; `core.list_capabilities` is
   unchanged.

Desktop: Company & access gets a Managers section and the command centre an Assigned work panel,
both behind `JENTRA_ORGANIZATION_CONTROL_CANDIDATE`.

### Phase 3 — Mobile enrollment backend (candidate and tests)

- `mobile-enrollment` edge function and SQL candidate: shared login (set, rotate, lockout);
  submission (display name kept apart from the official HR/payroll name, photo in a private bucket,
  optional employee or mobile number, device public key); review queue (approve with roster link
  and branch, return with a note, reject); device approval; signed-challenge session; revocation.
- Permissions to manage and review enrollment for People and for Field Sales.

Done when the isolated database suite covers a wrong password and lockout, duplicate and
interrupted submissions, a wrong request secret, approve/return/reject, one approved phone per
person per app, branch scope, phone change and exit, and the combined installer stays green.

**Status (11 December 2026): built, not installed.** Candidate
`supabase/candidates/20261211090000_mobile_enrollment.sql`, edge function
`supabase/functions/mobile-enrollment/`, PGlite suite
`supabase/candidates/tests/mobile_enrollment.test.mjs` (90 checks, also run inside
`combined_candidate_install.test.mjs`) and function tests
`supabase/functions/tests/mobile_enrollment.test.mjs`. Every case above is covered and the
combined installer is green locally. Notes for Phase 4: Employee self-service changes still
need an aal2 session, so the app needs an MFA step or a decision before it can submit leave;
an approved Sales phone gets the new system role `field_sales.rep`.

### Phase 4 — Employee and Sales app enrollment

- Shared login → name and photo → own request status only → approved → phone sign-in, with the
  Keystore key, resubmission after return and retry after an interrupted upload.

Done when the original mobile pilot cases pass on Android devices.

**Status (11 December 2026): built behind a flag, not on devices.** Both apps show enrollment in
place of password sign-in when built with `JENTRA_MOBILE_ENROLLMENT_CANDIDATE=true` on Android
(the Sales app also needs `FIELD_SALES_CANDIDATE_ENABLED=true`); with the flag off, or on the web,
sign-in is unchanged. Shared code: `packages/jentra_platform/lib/mobile_enrollment.dart` (client
for the `mobile-enrollment` function, controller, screens). Each app has a Kotlin channel
(`MobileEnrollmentChannel.kt`) that keeps a non-exportable P-256 key in the Android Keystore
(StrongBox when available) and returns a re-encoded JPEG without metadata; no new package. The
approved session is placed on the app's existing Supabase client (`auth.setSession`), so the
existing Employee and Field Sales APIs are used unchanged. Tests with fakes cover the shared
login error and lockout, submission, the four status screens, resubmission, interrupted-upload
retry (same submission id, also after a restart), sign-in and a revoked device
(`packages/jentra_platform/test/mobile_enrollment_test.dart` and one gate test per app).
Open: the original mobile pilot cases on real Android phones (owner); an MFA step or decision
for Employee self-service changes (aal2); Sinhala and Tamil text for the enrollment screens.

### Phase 5 — Remaining modules

| Area | Work and acceptance |
|---|---|
| HR and Payroll | Join leave, attendance, payslips and notifications end to end. EPF, ETF, APIT, corrections, filing exports and bank results confirmed by professional reviewers; the merged LK statutory payroll candidates install only after that review. |
| CRM, Sales and Field Sales | Quotation → order → stock reservation → delivery → invoice → receipt. Mobile orders apply assigned customers, prices, discounts and credit checks; customer confirmation and delivery acknowledgement stay separate. |
| Procurement and Inventory | Requisition → PO → partial receipt → supplier bill → payment → return. Transfers, counts, lot/serial, landed cost and valuation reconcile to the ledger. |
| Finance and tax | Opening AR/AP import reconciled with the approved trial balance, ageing, bank, stock and assets. Rehearse the first close, FX, tax and reports at real volume; snapshot totals with paged drill-through above report limits. VAT, SSCL and WHT candidates install after professional approval. |
| Projects, Service and Fixed assets | Time, expense and milestone billing; service billing, reimbursement evidence, supplier AP and goods-to-asset through the existing invoice and posting commands. Test that one source document cannot post twice. |
| Assurance, Analytics and Integrations | Private evidence upload, review, digest, download and retention. Dashboard values reconcile to transactions. Exports, notifications and webhooks have delivery, retry and monitoring. Wave 6 AI (PR #43) keeps its own approval stage. |

### Phase 6 — Pilot and first release

- Create the production project from the aligned migrations; rehearse the migration and a backup
  restore that includes private photos and documents.
- Mobile pilot: two organizations and two branches, two people enrolling through the same HR or
  Sales login, plus wrong profile, duplicate submission, interrupted upload, phone change, password
  change, branch change and exit.
- Business acceptance: a named owner per department shows normal work and permission limits on
  staging, with evidence for the first Finance close, the Payroll bank reconciliation and a Sales
  mobile order through delivery and invoice.
- Release Admin and manager work on Windows and web, Employee and Sales on Android, to one pilot
  organization first. iPhone follows in the next phase.

Prepared on 11 December 2026 (no hosted project was created or changed):

- [x] Production runbook with every irreversible and paid step marked, the pending candidates of PRs
  #44–#50 in install order, Edge functions with `verifyJwt` and secret names, schedulers for
  `subscription-handover` and the enrollment photo purge, and the J Panel operator account:
  [first-release-runbook.md](../release/first-release-runbook.md),
  [install record template](../release/install-record-template.json).
- [x] Migration rehearsal (`tools/release-rehearsal/migration-rehearsal.mjs`): tracked migrations and
  the selected candidates on an empty PGlite database (or `--local-stack`), ledger checked for unknown,
  missing and duplicate versions, RLS probe, JSON report. In CI with its test; 169 ledger rows with
  the 9 pending candidates on this branch.
- [x] Backup and restore rehearsal for a local stack (`tools/release-rehearsal/backup-restore-local.mjs`)
  covering private bucket objects, plus the hosted procedure:
  [backup-restore-rehearsal.md](../release/backup-restore-rehearsal.md). The two-stack run needs
  Docker and has not been run yet.
- [x] Pilot plan and cases with evidence slots: [pilot](../release/pilot/pilot-plan.md).
- [x] Department acceptance checklists: [acceptance](../release/acceptance/README.md).
- [x] Release gate: [release-gate.md](../release/release-gate.md); CI now compiles the Sales Android
  release and the Windows build waits for it.
- [x] Runbook B1: candidate `20261212090000_wave5_project_url.sql` reads the Wave 5 base URL from
  each project's Vault secret `jentra_project_url` and fails closed without it; runbook step 3.7 and
  candidate #12. Not installed; the development project needs the secret before or with it.
- [ ] Owner: resolve runbook blockers B2–B5 (the Sales default URL, the business-date rule against payroll, a production Sales identity, AAL2 for Employee
  writes).
- [ ] Owner: run the local backup and restore rehearsal, then the runbook, the pilot, acceptance and
  the gate.
