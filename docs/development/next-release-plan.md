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
- [x] Owner: install `20261201120000_identity_tables_force_rls.sql` on the development project (no
  behaviour change; the tables' owner bypasses RLS) and copy it into `supabase/migrations/`
  (installed 15 December 2026 as `20261214233353`).
- [x] Drop the four-table exceptions in the wave 4 and wave 5 security suites (16 December 2026).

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
- [x] Owner: install the candidate on the development project and copy it into
  `supabase/migrations/` (installed 15 December 2026 as `20261214233629`).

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

**Status (15 December 2026): candidate installed on the development project as
`20261214234100`; the `mobile-enrollment` edge function (v1) and the photo purge job were deployed
the same day.** Candidate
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

#### Inventory (6 December 2026)

Prefixes: `M` = [`supabase/migrations/`](../../supabase/migrations/) (installed), `C` =
[`supabase/candidates/`](../../supabase/candidates/) (pending, not installed), `F` =
[`supabase/functions/`](../../supabase/functions/), `D` =
[`apps/jentra_desktop/lib/src/features/`](../../apps/jentra_desktop/lib/src/features/), `T` =
`supabase/tests/` and `supabase/wave_tests/` (pgTAP unless `.mjs`). File names drop their timestamps.

| Area | Exists | Still needed for acceptance | Blocked on |
|---|---|---|---|
| HR and Payroll | M `wave4_calendar_*`, `wave4_attendance_intervals`, `wave4_leave_ledger`, `wave4_synthetic_payroll`, `wave4_payroll_corrections`, `employee_*`, `people_*`; C `lk_statutory_payroll`, `lk_statutory_returns`; F `employee-push-dispatch`, `people-private-documents`, `people-private-purge`; D `people/`; Employee app (leave, attendance, payslips, notifications); T `wave4_{leave,attendance,payroll,payroll_corrections,private_hr}_installed_test.sql`, `people_leave_range.test.mjs`, `C/tests/lk_statutory_*_test.sql` | One isolated suite joining leave → attendance → payroll run → payslip → Employee notification on the installed state; bank result import tested with a real bank file layout | EPF, ETF, APIT, corrections and filing exports: professional review, then the LK candidates install |
| CRM, Sales and Field Sales | M wave 3 CRM, quotation, order/credit/reservation, `complete_delivery_receivables`, `inventory_reservation_release`, `field_*`; M `sales_legal_entity_business_date` (installed 15 December 2026); F `field-sales-mail`; D `crm/`, `sales/`, `reservations/`, `receivables/`, gateway [`supabase_lead_to_cash_gateway.dart`](../../packages/jentra_platform/lib/src/supabase_lead_to_cash_gateway.dart); Sales app; T `wave3_lead_to_cash_foundation_test.sql`, `wave3_finance_receivables_installed_test.sql`, `C/tests/field_*.test.mjs`, `combined_field_sales_staged.test.mjs`, [`order_to_cash_slice.test.mjs`](../../supabase/tests/order_to_cash_slice.test.mjs) | Office order to cash: done (slice below). Mobile: assigned customers, price policies, discount ceilings and credit review are tested per command (`field_sales_governance`, `field_progression`); still one suite from a Field Sales order through delivery acknowledgement, invoice and receipt | Nothing |
| Procurement and Inventory | M `procurement_*` (requisition → sourcing → PO → goods receipt → supplier bill → settlement → purchase return), `payable_allocation_corrections`, `inventory_transfers`, `inventory_stock_counts`, `wave3_count_partitions`, `inventory_landed_value`, `wave3_landed_extensions`, `inventory_valuation_reports`, `wave3_negative_stock_policy`, `wave3_grni_control_reconciliation`; D `procurement/`, `inventory_transfer/`, `stock_count/`, `inventory_valuation/`, `landed_value/`, `negative_stock/`; T `wave3_{procurement,goods_receipts,inventory_transfers,inventory_valuation,landed_*,count_partitions,control_procurement}_test.sql` | Done: [procure-to-pay slice](#second-slice-procure-to-pay-and-inventory-11-december-2026) | Nothing |
| Finance and tax | M `manual_journals`, `ar_ap_control_reconciliation`, `bank_reconciliation`, `wave3_period_governance`, `wave3_financial_statements`, `wave3_budgets`, `wave3_tax_control_reconciliation`, `wave3_close_control_review`, `wave3_governed_report_exports`; C `finance_opening_import`, `finance_opening_reversal`, `lk_vat_workpaper`, `lk_sscl_workpaper`, `lk_wht_schedule`; D `finance/`, `finance_opening/`, `close_review/`, `period_fx/`, `financial_statements/`, `report_export/`, `bank_reconciliation/`; T `wave3_{period,close_review,financial_statements,bank,tax_*,report_exports}_test.sql`, `C/tests/finance_opening_*.test.mjs`, [`tools/accounting-cutover/rehearse.mjs`](../../tools/accounting-cutover/rehearse.mjs) | Opening AR/AP reconciled with an approved trial balance, ageing, bank, stock and assets; snapshot totals with paged drill-through above report limits | First close, FX, tax and reports at real volume need real company data; VAT, SSCL and WHT need professional approval |
| Projects, Service and Fixed assets | M `wave4_projects_time`, `wave4_project_expenses_billing`, `project_milestones`, `wave4_project_expense_evidence`, `wave4_service`, `service_asset_equipment`, `wave4_fixed_assets`, `wave4_*_payroll_impacts`; F `expense-private-documents`, `expense-private-purge`; D `projects/`, `service/`, `assets/`; T `wave4_{projects,project_finance,milestones,service,assets,asset_equipment,expense_evidence}_installed_test.sql` | Done: [post-once suite](#projects-service-and-fixed-assets-post-once-11-december-2026); still open: a receipt or bill linked capitalisation; payroll pay dates against the business-date candidate resolved in the candidate, pending owner review | Owner review of the payroll business-date exemption |
| Assurance, Analytics and Integrations | M `assurance_*` (15), `wave3_dashboard_metrics`, `wave3_notifications`, `wave5_*`; F `assurance-evidence-download`, `assurance-evidence-verify`, `wave5-receiver`, `wave5-runtime`; D `assurance/`, `analytics/`, `operations/`; `workers/wave5`; T `assurance_installed_test.sql`, `wave5_*_test.sql`, `wave3_dashboard_metrics_test.sql`; Wave 6 spec [`WAVE6_AI_ASSISTANT_SPEC.md`](../blueprint/wave6/WAVE6_AI_ASSISTANT_SPEC.md) | Dashboard values reconciled to posted transactions in one suite; delivery, retry and monitoring evidence for exports, notifications and webhooks on the hosted project | Wave 6 AI: owner approval of PR #43 |

#### First slice: order to cash (6 December 2026)

[`supabase/tests/order_to_cash_slice.test.mjs`](../../supabase/tests/order_to_cash_slice.test.mjs) starts
from `pendingInstall()`, applies the tracked migrations and then the 9 pending candidates, and drives
each step through its client RPC as an AAL2 user. Every step exists and passes:

| Step | Commands | Checked |
|---|---|---|
| Quotation | `upsert_sales_quotation`, submit, `decide_operational_approval`, accept | Seller cannot approve own quotation; another user approves |
| Order | `convert_quotation_to_order`, confirm | Quotation `converted`; order keeps source and total; credit decision recorded |
| Reservation | `reserve_sales_order_stock` | Allocated 4 of 10 on hand |
| Delivery | `upsert_delivery`, submit, `post_delivery` | On hand 6, allocation consumed, carrying value 600 → 360, COGS/inventory journal 240 |
| Invoice | `upsert_sales_invoice` from delivery lines, submit, `post_sales_invoice` | One AR item of 600, AR/revenue journal; retry returns the original receipt; a new post command is refused; order fully invoiced |
| Receipt | `upsert_customer_receipt`, submit, `post_customer_receipt`, `allocate_customer_receipt` | Invoice and receipt residuals 0, cash/AR journal, credit exposure 0; all three journals balance |

No gaps, so no new candidates. Master data (accounts, mappings, period, sequences, workflows,
opening stock) is seeded directly, as the wave 3 receivables suite does.

#### Second slice: procure to pay and inventory (11 December 2026)

[`supabase/tests/procure_to_pay_slice.test.mjs`](../../supabase/tests/procure_to_pay_slice.test.mjs) has the
same shape as the order-to-cash slice: tracked migrations, then the 9 pending candidates, every step
through its client RPC as an AAL2 user, approvals by a second user. Each posting command is retried
(same receipt, nothing new) and re-sent as a new command (refused). Every step exists and passes:

| Step | Commands | Checked |
|---|---|---|
| Requisition | `upsert_purchase_requisition`, `transition_purchase_requisition` | Buyer cannot approve own requisition; another user approves; no ledger effect |
| Purchase order | `upsert_purchase_order` from the requisition, `transition_purchase_order` | Total 600; buyer cannot approve own order; another user approves |
| Partial receipt | `post_goods_receipt` (6 of 10, and 2 of 4 lot-tracked with a lot code) | Stock 6 at 300 and 2 at 50; lot balance 2; PO received quantities; inventory/GRNI journal 350; posts once |
| Supplier bill | `upsert_supplier_bill` from receipt lines, `post_supplier_bill` | One AP item of 350; GRNI/AP journal; no stock value added; posts once |
| Payment | `upsert_payment_proposal`, `transition_payment_proposal`, `post_supplier_payment` | Buyer cannot approve own payment; bill residual 0; AP/bank journal; posts once |
| Return | `post_purchase_return` against the bill | Stock 4 at 200; supplier credit -100; AP/inventory journal 100; posts once |
| Landed cost | `preview_inventory_value_adjustment`, `post_inventory_value_adjustment` on the untouched lot receipt | 30 capitalised, nothing to variance; posts once; a returned or counted receipt is refused for review (`LANDED_RECEIPT_DISPOSITION_REVIEW`) |
| Transfer | `transfer_stock` (immediate, plain and lot lines) | Carrying cost moves with the stock, including the landed freight on the lot; lot balance moves; no journal |
| Count | `upsert_stock_count`, `transition_stock_count`, `post_stock_adjustment` | Counter cannot approve own count; shortage of 1 posts variance/inventory 50; posts once |
| Valuation | `generate_inventory_valuation_report` | Report and ledger both 230 with difference 0; GRNI 0; only the return credit left on AP; six balanced journals |

No gaps, so no new candidates. Bills must be due on or before the payment date to be proposed
(`PAYABLE_ITEM_INELIGIBLE` otherwise), and landed cost offsets must be expense accounts.

#### Projects, Service and Fixed assets: post once (11 December 2026)

[`supabase/tests/projects_service_assets_post_once.test.mjs`](../../supabase/tests/projects_service_assets_post_once.test.mjs)
reuses the fixtures of the generated Wave 4 installed suites, which already drive each flow through the
client commands with independent approvals, in the isolated runtime with a six-function pgTAP stand-in
([`wave4_tap_stub.mjs`](../../supabase/tests/wave4_tap_stub.mjs)). Every fixture assertion passes, and the
suite adds post-once checks after each posting:

| Source | Fixture | Checked after posting |
|---|---|---|
| Expense billing and expense post | `wave4_project_finance` | Invoice has one journal and one receivable; billing post replays; a new post at the current versions is refused (`PROJECT_BILLING_STATE_INVALID`); the billed source cannot be prepared again (`PROJECT_BILLING_SOURCE_UNAVAILABLE`); the invoice cannot be posted directly (`DOCUMENT_NOT_APPROVED`); the approved expense cannot post again; no journal added |
| Milestone billing | `wave4_milestones` | Same billing checks |
| Time billing | `wave4_project_billed_payroll_impacts` | Same billing checks, on the replacement invoice after a credit |
| Service billing | `wave4_service_payroll_impacts` | Same billing checks |
| Reimbursement evidence | `wave4_expense_evidence`, `wave4_project_expense_evidence_integration` | Fixture assertions (settlement, reversal, private evidence) |
| Asset capitalisation | `wave4_assets` | One capitalisation effect; the posted proposal cannot post again (`ASSET_PROPOSAL_STALE`); the same source evidence cannot be capitalised twice (`ASSET_SOURCE_ALREADY_OWNED`); no journal added |

Supplier AP posting once is covered by the procure-to-pay slice. Findings (no new candidate):

- **Candidate conflicted with installed payroll: resolved, approved (B3) and installed on the
  development project on 15 December 2026 (`20261215032424`).**
  `20261213092000_sales_legal_entity_business_date` made `finance.flow_post_journal` refuse any
  journal dated after the entity business date, and installed payroll posts run, correction and
  correction-settlement journals ahead of today (the fixtures go up to 25 days). Installed payroll has
  no forward limit of its own: it only orders its dates (a correction on or after the run period end;
  correction reversals and settlements no earlier than the correction; settlement reversals no earlier
  than the settlement) and locks an open fiscal period. The candidate, edited in place because it was
  not installed then and nothing pinned its text, now keeps the rule for every source except those six payroll
  source types (`payroll`, `payroll_reverse`, `payroll_correction`, `payroll_correction_reverse`,
  `payroll_correction_settlement`, `payroll_correction_settlement_reverse`), and lets them through only
  when the source id is that payroll record, in the same tenant, entity and branch and in the state
  that step posts from, on the dates payroll enforces. Run cash settlements keep the rule; the open
  period stays the outer bound. The candidate's runner covers the exemption and its refusals, and the
  suite now runs every fixture with the candidate applied. The owner approved the rule as built
  (B3, 14 December). A forward limit for payroll journals (payroll has none to reuse) is an open
  follow-up for a later candidate, not a condition on this one.
- **LK statutory payroll candidates tripped the Wave 4 payroll inventory checks: resolved.** With
  `20261120090000_lk_statutory_payroll` applied, the time and service billing fixtures failed three
  checks. `nine correction tables forced RLS` counted exactly 24 forced-RLS payroll tables (the LK
  candidate adds four, so 28): the fixture was too strict, and now checks that every `people_payroll`
  table forces RLS, with at least the installed 24. `trusted payroll helpers are denied to clients` and
  `all trusted correction helpers denied` found the trigger guards `statutory_rule_guard` and
  `statutory_set_guard` executable by `authenticated` through the default grant: a real hardening gap,
  fixed in the candidate by revoking both from `public`, `anon` and `authenticated` (a grants-only
  change; the statutory rules, tables and calculations are unchanged and still await professional
  review). The suite now runs all seven fixtures with every pending candidate, the LK pair included.
- **Goods-to-asset has no receipt or bill link.** Assets are capitalised through `assets_command`
  `opening` with an offset account and a free source reference; ownership of that reference is enforced
  once, but nothing ties it to a posted goods receipt or supplier bill. A capitalisation command that
  takes a receipt or bill line would need a new candidate.

#### HR and Payroll join (14 December 2026)

[`supabase/tests/hr_payroll_join_slice.test.mjs`](../../supabase/tests/hr_payroll_join_slice.test.mjs)
runs twice on the installed state with every pending candidate: once without the LK statutory pair and
once with it. Both pass: 268 checks per baseline, made up of the 55 join checks, the installed payroll
fixture (72) and the corrections fixture with post-once checks (141). EPF, ETF and APIT figures are not
judged. The join drives each step through its client command as an AAL2 user:

| Step | Commands | Checked |
|---|---|---|
| Account link | `people_hr_command` (`link_initiate`, `link_accept`) | The employee's own account is linked |
| Leave | `people_leave_policy_command`, `people_leave_grant_command`, `people_leave_request_command` | Self-decision refused; an independent approval against the balance version; one `leave` notification to the employee |
| Attendance | `people_attendance_command` | Self-approval refused; independent approval; one `attendance` notification |
| Payroll run and payslip | `people_payroll_configure`, `people_payroll_command` | The run's sources are the approved attendance and leave; self-approval refused; posts once (retry replays, a new key is refused); one `payroll` journal, two input seals, obligations 1030 equal the journal credits; one `pay` notification; the employee reads their own payslip (net 900) and not the run |
| Branch scope | runs, payslips | Branch manager refused on the other branch; outsider refused |
| Settlement | `people_payroll_settlement` | Overpayment refused; 900 recorded once with transfer evidence; net obligation clears to 0 |
| Bank reconciliation | `bank_reconciliation_command` | A separate treasury user imports the statement (replay, duplicate refused) and matches the transfer exactly (rematch refused); every journal balances and the bank ledger equals the statement closing balance |

Finding (no candidate): **there is no payroll bank-result file import.** The transfer is shown by
an ordinary statement import and match. A bank result file (success or failure per employee, returned
payments) would need a new command.

#### Field Sales: order to delivery acknowledgement, invoice and receipt (14 December 2026)

[`supabase/tests/field_sales_order_to_receipt_slice.test.mjs`](../../supabase/tests/field_sales_order_to_receipt_slice.test.mjs)
runs on the installed state with every pending candidate and `enableFieldSalesModule`. It passes with
55 checks. A field representative orders for an assigned customer through the mobile commands:
- the price comes from the governed policy, and an arbitrary price, a discount above the ceiling or an
  unassigned customer is refused;
- a second representative sees neither the customer nor the request.

The rest of the flow:
1. The company approves the discount independently (the representative cannot) and gets a draft
   canonical order.
2. The customer accepts by email link and a separately sent code, through the real mail worker with a
   stub provider. The order stays in draft.
3. The company confirms only with a current credit review digest (a changed exposure needs a fresh
   review), and the representative cannot confirm.
4. The order is delivered in full and posts once.
5. The customer acknowledges the delivery through its own link and code. A delivery token cannot open
   the order response, and the acknowledgement creates no invoice or receipt.
6. The order is invoiced and receipted through the order-to-cash commands. Each posts once; the
   receivable equals the approved discounted total; allocation settles both items and clears the
   credit exposure; every journal balances.

The Field Sales exercises under `supabase/candidates/tests` each run right after their own candidate,
so `combined_field_sales_staged` stays the per-candidate check, and this suite checks the final
installed state.

Finding, **new candidate** `20261214090000_field_mail_order_current_qualifier.sql` (installed on the
development project on 15 December 2026 as `20261215032432`):
- **Order confirmation mail cannot be claimed since the delivery acknowledgement install.**
  `20261118103952_field_sales_delivery_acknowledgement` renamed `field_sales.mail_current` to
  `mail_current_before_delivery`, but the renamed body still qualifies its parameter as
  `mail_current.id`. PL/pgSQL resolves that qualifier against the function's current name.
- So every `order_link` and `order_code` claim failed with "missing FROM-clause entry for table
  mail_current", and no order confirmation link or code could be sent on the development project
  until the fix was installed on 15 December 2026. Delivery messages kept working.
- The staged suite missed it because it runs the mail exercise before the delivery candidate.
- The candidate replaces only that body; signature, security and grants are unchanged. Installed on
  the development project on 15 December 2026 (`20261215032432`).

#### Assurance and Analytics reconciliation (14 December 2026)

[`supabase/tests/assurance_analytics_reconciliation.test.mjs`](../../supabase/tests/assurance_analytics_reconciliation.test.mjs)
runs on the installed state with every pending candidate. It passes:

- **Analytics** (194 checks). The installed receivables fixture (182 checks) posts:
  - invoices, receipts, returns and allocations;
  - a USD settlement with an exchange gain;
  - a receivable control mapping change.

  Then, as the fixture's AAL2 user, `api.wave3_dashboard` is reconciled:
  - AR aging totals per currency (287.66 LKR, 20 USD) equal the open-item residuals recomputed from
    the raw allocations, with matching item counts and credit bucket;
  - base residuals (5,987.66) equal the ledger balance of both receivable control accounts, the
    foreign-currency gain included;
  - base-currency cash controls show their account's ledger balance;
  - controls whose basis is ambiguous (several bank records on one GL account, or a foreign currency
    on a base-currency account) are flagged with their differences, not shown as reconciled.

  The only ledger lines left out are the fixture's own deliberate `synthetic_control_gap`.
- **Assurance** (436 checks). The installed fixture runs unchanged, covering:
  - private evidence upload and the storage guards (39);
  - independent review (26);
  - the evidence cutoff digest (13);
  - legal holds, placed and released by someone else (5);
  - the A11 metrics against seeded rows (24).

  CI ran it only through `supabase test db`, on the migrations alone.

The isolated `storage.objects` stand-in had no unique `(bucket_id, name)` key, which Supabase storage
has. The suite adds it, and the fixture's overwrite check then passes. **Hosted delivery evidence waits
for Phase 6:** evidence bytes on a real project, signed download URLs and delivered reminder or digest
mail.

#### Finance and tax: first period close rehearsal (14 December 2026)

[`supabase/tests/first_period_close_rehearsal.test.mjs`](../../supabase/tests/first_period_close_rehearsal.test.mjs)
runs on the installed state with every pending candidate, on synthetic data only, and passes with 1,034
checks. The installed read-plans fixture (1,005 checks) runs unchanged and covers:
- soft lock;
- a closing-rate FX revaluation, a replacement run and a linked reversal;
- a blocked hard close that requires a current FX run;
- a clean hard close;
- a reopen that needs recent MFA and an independent approver;
- trial balance, P&L and balance sheet snapshots that later postings cannot rewrite.

The rehearsal (29 checks) then takes the fixture's report entity, with posted July and August activity
and no closed period yet, through its first close:

1. July soft locks, and an ordinary July posting is refused.
2. The first hard close attempt is **blocked** and lists the real open work: no bank statement
   coverage, four unmatched bank journals and a July-only account with no cash-flow classification.
   July stays soft locked.
3. Each item is resolved through its command: a dated cash-flow mapping, a July statement import and
   one match per movement. Then July hard closes with no exceptions, and an ordinary posting is
   refused.
4. A July trial balance snapshot equals the July ledger and balances; a retry returns the same
   snapshot.
5. A reopen request is refused to its requester and approved by a second user. A late non-cash
   adjustment posts, and July closes again; both closes stay in the history.
6. The frozen snapshot and its evidence are unchanged, and a new snapshot differs by exactly the
   adjustment.

Close-order note for the first real close (no candidate):
- the period moves only open → soft locked → hard locked, and back to open through an independent
  reopen, so a soft lock cannot be undone directly;
- bank matches carry a posting date that must fall in an open period, so a soft-locked month's
  statements are best matched before the soft lock;
- otherwise date the match in the next open month, which the close accepts.

Owner-gated, **not installed and not rehearsed here**:
- the opening AR/AP import reconciled with real company data and the approved trial balance.

The VAT, SSCL and WHT candidates and the LK statutory payroll pair were installed on the development
project on 16 December 2026 (`20261216180540`–`20261216182014`,
`docs/verification/dev-install-20261216/installation-record.json`), ahead of professional review.
Production still waits for the professional payroll and tax reviews.

Finding (no candidate): **receipt allocation dates against UTC.** `api.allocate_customer_receipt` refuses
a posting date after the UTC date. The business-date candidate
`20261213092000_sales_legal_entity_business_date` (installed on the development project on 15 December
2026) dates documents by the entity's business day
(Colombo).
- Between 00:00 and 05:30 Colombo time, a receipt dated "today" cannot be allocated on its own date.
  The order-to-cash slice fails at its allocation step in that window (seen at 00:14 on 14 December).
- Owner to decide whether the allocation check should follow the entity business date with the
  candidate.

The isolated suites need the pinned PGlite runtime in `build/launch-validation-runtime`, installed by
the same `npm install` CI runs. They do not need the pgTAP download: the generated fixtures run on the
stand-in.

#### Proposed order for the remaining areas

1. ~~Procurement and Inventory slice~~ (done, 11 December).
2. ~~Projects, Service and Fixed assets "post once" suite~~ (done, 11 December; two findings above).
3. ~~HR and Payroll join suite~~ (done, 14 December; with and without the LK pair).
4. ~~Field Sales order through delivery acknowledgement, invoice and receipt~~ (done, 14 December;
   new candidate `20261214090000_field_mail_order_current_qualifier.sql`).
5. ~~Assurance and Analytics reconciliation suite~~ (done, 14 December); hosted delivery evidence
   after Phase 6 creates production.
6. Finance and tax: ~~first close rehearsal on synthetic data~~ (done, 14 December). The opening
   reconciliation with real company data, and the LK payroll and VAT, SSCL and WHT installs, stay
   owner-gated until professional review.

### Phase 6 — Pilot and first release

#### Candidate versions (13 December 2026)

Three pending candidates carried versions older than the newest tracked migration
(`20261118104021`), so `supabase db push` would refuse them in their own position, and the isolated
suites rehearsed an order production cannot take. They are renamed (byte-identical apart from the fix below) after
every other pending candidate (the newest, `20261212090000_wave5_project_url`, is on PR #52) and in the
same relative order:

| Was | Now |
|---|---|
| `20261104090000_finance_opening_import.sql` | `20261213090000_finance_opening_import.sql` |
| `20261104150000_finance_opening_reversal.sql` | `20261213091000_finance_opening_reversal.sql` |
| `20261105100000_sales_legal_entity_business_date.sql` | `20261213092000_sales_legal_entity_business_date.sql` |

The business-date candidate also shared its version with the installed
`20261105100000_organization_availability`. MCP `apply_migration` records the install time as the
version whatever the file is called, and `installed_candidates.mjs` matches a copy by the name after
the version, so neither install path changes. `supabase/tests/candidate_versions.test.mjs` (CI) now
refuses any pending candidate that is not after the newest tracked migration or that shares a version.
The reversal candidate's header comment still names the import file by its old version; it stays as
written.

The new order exposed a defect the old versions hid: the two finance opening candidates created
`finance.opening_batches`, `opening_lines`, `opening_reversals` and `opening_reversal_lines` without
the organization write lock, and only the LK candidates' later `install_write_guards()` call covered
them. Installed first, as the runbook orders, every organization freeze or purge would have refused
with `ORGANIZATION_INVENTORY_NOT_READY`. Both candidates now end with the same guarded
`install_write_guards()` block the LK candidates use (the only content change, approved as an
exception to renames-only), and `supabase/tests/finance_opening_write_guards.test.mjs` (CI) checks
the lock on every `finance.opening_*` table with no LK candidate applied. The runbook install order is
safe again. When PR #51's runbook meets this branch,
its install-order list (rows 1 to 3, which move to the end with the ⏫ marks and the "older than the
newest tracked migration" note removed) and blocker B3 take the new names.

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
- [x] Owner: resolve runbook blockers B2–B5 (the Sales default URL, the business-date rule against payroll, a production Sales identity, AAL2 for Employee
  writes). B3 and B5 were decided on 2026-12-14: candidate 12 approved as built, and Employee writes use the
  app's authenticator step.
- [ ] Owner: run the local backup and restore rehearsal, then the runbook, the pilot, acceptance and
  the gate.
