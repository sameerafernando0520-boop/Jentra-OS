# Phase 1 — subscription to Admin handover: readiness, gaps and owner walkthrough (1 December 2026)

Scope: [Phase 1 of the next release plan](../../development/next-release-plan.md). Target is the development
project `xpdoufauvrbdmxgngetv` (no production project exists). Every query below is a `SELECT`; nothing was
installed, deployed or written. Machine-readable record: [readiness-20261201.json](readiness-20261201.json).

## 1. What the hosted project looks like today

| Area | Finding | Meaning |
|---|---|---|
| Installed APIs | All 26 subscription and platform checkout functions exist. Grants are right: 15 customer and operator calls are `authenticated` only, 11 worker calls are `service_role` only, nothing is `anon`. | The installed SQL matches the candidates (installation record, 31 of 31 identical). |
| Checkout switches | `enabled = false`, `enforce_checkout = true`. | A buyer cannot order, verify an email or see a catalogue yet. Enabling is a documented privileged SQL step, not an operator API. |
| Bank details | Not saved (`bank` is null). | An order for a priced plan fails with `SUBSCRIPTION_BANK_UNAVAILABLE`. |
| Packages | 8 plans, none priced (`price_minor` null), none published. Five are synthetic test plans. | Nothing can be sold until the owner prices and publishes at least one in J Panel. |
| Orders and jobs | 0 orders, 0 handover jobs, 0 events, 0 verified buyers. | The flow has never run on this project. |
| J Panel operator | One operator, active, `organization_manage` true, `health_read` and `grant_manage` false, TOTP factor verified, last sign-in 18 Nov 2026, 0 access events. | Sign-in with MFA is possible; no operator action is recorded yet. |
| Handover worker | Edge Function `subscription-handover` v2 is deployed. **No scheduler calls it**: `cron.job` holds only three inactive `wave5` jobs (last run 13 Oct), Vault has no `jentra_subscription_handover_*` entries, and the function log has no calls. Its five secrets cannot be read from SQL. | Even after a paid order the first Admin credentials would never be sent. |
| Data | `core.tenants` 0, memberships 0, `people.employees` 0, auth users 1 (the operator), Field Sales tables empty. The 501 trial tenants named in the 20 October record are gone. | Employee and Sales checks have nothing to sign in to until the walkthrough creates a company. |
| Employee / Field Sales APIs | 35 `employee_*` functions (32 `authenticated`, 3 `service_role`) and 35 `field_*` functions (23 `authenticated`, 2 `service_role`, 6 `anon` by design for the customer link and code, 4 internal with no client grant). `field-sales-mail`, `employee-push-dispatch` and `expense-private-*` are deployed; no scheduler and no `field_sales.mail_policies` row. | The data APIs are installed; the mail and push workers are not running. |

## 2. Gap table (static review plus hosted state)

Status: **present** = source exists and is installed; **partial** = works with a limit worth a decision; **missing** = needs an
action before the step can run. File references are to `supabase/candidates/` (SQL), `supabase/functions/subscription-handover/`
and `apps/jentra_desktop/lib/src/features/`.

| # | Plan step | Status | Evidence and what is missing |
|---|---|---|---|
| G1 | Enable checkout | partial | Only `update billing.subscription_checkout_settings set enabled = true` (rollout guide `docs/development/subscription-checkout-rollout.md:30`). Enforcement has an operator API (`platform_set_checkout_enforcement`), enabling does not. Owner runs the SQL; build an operator call only if wanted. |
| G2 | Package price and publication | present | `platform_save_package`, `platform_save_subscription_publication` (`20261106100000…:768`), J Panel `platform_organization_screen.dart:291,395`. Hosted: no price, none published. |
| G3 | Bank details | present | `platform_save_subscription_bank` (`…:723`), J Panel `subscription_control.dart:145`. Hosted: not saved. |
| G4 | Order | present | `subscription_create_order` (`…:549`), replay-safe, one open order per buyer, 7-day deadline, free plan settles at once (`:675`). Buyer screen `subscription_checkout_screen.dart:140`. |
| G5 | Buyer email verification | present | `subscription_issue/consume_buyer_verification` (`20261106101000…:8,21`), `org-identity` actions `request_purchase_email_code` / `verify_purchase_email_code` (`org-identity/handler.mjs:160,490`), screen `:127,315`. Needs the Resend sender and code secret (not verifiable by SELECT). |
| G6 | Bank reference | present | `subscription_submit_payment` (`…:682`); late reports accepted if the bank time is inside the quote window. Screen `:173`. |
| G7 | Review: match | present | `platform_review_subscription_payment` (`…:855`) requires reference, amount and bank time to match, then `checkout_settle` (`:460`). J Panel `subscription_control.dart:235,314`. |
| G8 | Review: mismatch held | **partial** | A mismatch raises `SUBSCRIPTION_PAYMENT_NOT_MATCHED` / `SUBSCRIPTION_VERIFIED_PAYMENT_REQUIRED` (`:889-896`) and the order simply stays `under_review`. There is no hold state, hold note or reviewer queue flag, and the `exception_reason` text is stored only on approve/reject. **Owner decision:** is "stays under review with an error" the intended hold? |
| G9 | Review: reject | present | Reason of 5+ characters, status `payment_rejected`, buyer can resubmit (`:900`, `:701`). |
| G10 | Duplicate bank reference | present | `subscription_payment_references` fingerprint plus `reserve_subscription_payment_reference` (`…:117,946`); walkthrough step 11 proves it. |
| G11 | Activation | present | `checkout_settle` creates tenant, legal entity, head-office branch, `tenant_owner` role, subscription, activation ledger row and the handover job (`:473-533`). |
| G12 | Handover scheduler and secrets | **missing (environment)** | Worker code is complete (`handler.mjs`), but the guide's `cron.schedule('jentra-subscription-handover', …)` and the five secrets are not in place on the hosted project. This is the privileged environment step in `docs/development/subscription-handover.md`; no code change is indicated. |
| G13 | First Admin credentials and forced change | present (unverified end to end) | `subscription_claim/stage/register/finish_handover`, `subscription_authorize_password_change`, `core.subscription_guard_session_start` (`20261106101000…:62-455`). The desktop sign-in and forced-change screens were not reviewed in this pass. |
| G14 | Reissue after failed delivery | partial | `subscription_reissue_handover` (`…:254`), buyer button `subscription_checkout_screen.dart:181,517`, J Panel `subscription_control.dart:249`. Allowed only when the job is `failed` or `sent` and at least a minute old. A job left `pending` (for example with no scheduler) cannot be reissued or requeued by an operator. |
| G15 | Renewal | present | `subscription_create_order` renewal branch (`…:578-625`), `checkout_settle` renewal branch (`:498-518`), renewal card (`subscription_checkout_screen.dart:358`). Renewal creates no handover job, by design. |
| G16 | Operator access | present | One MFA-enrolled operator with `organization_manage`. |

**Build recommendation: nothing yet.** G12 and G1 are environment steps the owner performs; G8 and G14 are decisions to take
after the walkthrough shows how they feel in use.

## 3. Owner walkthrough

The owner performs every sign-in, code entry, email action and bank-detail entry. Claude runs only the `SELECT` listed after each
step and appends the result to the evidence record. Use a controlled mailbox you own for the buyer and synthetic bank references
such as `SYN-001`. Do not paste passwords, codes or temporary passwords into the chat; the queries never read them.

### Before step 1 — privileged setup (owner, outside the session)

Do these only on `xpdoufauvrbdmxgngetv`, following `docs/development/subscription-handover.md`.

- **S1 Secrets.** Set the Edge secrets `JENTRA_SUBSCRIPTION_HANDOVER_KEY`, `JENTRA_SUBSCRIPTION_HANDOVER_SECRET`,
  `JENTRA_IDENTITY_RESEND_API_KEY`, `JENTRA_IDENTITY_MAIL_FROM`, `JENTRA_IDENTITY_CODE_SECRET`.
- **S2 Scheduler.** Add the Vault entries `jentra_subscription_handover_secret` and `jentra_subscription_handover_url`, then run the
  `cron.schedule` from the guide.
- **S3 Switch.** `update billing.subscription_checkout_settings set enabled = true where singleton;`

Expected: S2 appears in `cron.job` as active; S3 shows `enabled = true`.

```sql
select jobid, jobname, schedule, active from cron.job order by jobid;                       -- Q-cron
select name from vault.secrets where name like 'jentra_subscription_handover%' order by 1;  -- Q-vault (names only)
select enabled, enforce_checkout, bank is not null as bank_present, updated_at
  from billing.subscription_checkout_settings;                                              -- Q-settings
```

### J Panel and buyer flow

| Step | Owner action | Expected result | Evidence SELECT |
|---|---|---|---|
| 1 | Sign in to J Panel as `jentra.system1` with password and TOTP. | J Panel opens on the Organizations area. | `select u.last_sign_in_at, (select count(*) from auth.sessions s where s.user_id = op.actor_id and s.aal = 'aal2') aal2_sessions from intelligence_control.operators op join auth.users u on u.id = op.actor_id;` |
| 2 | Packages: price one plan in LKR, then publish it with description, features, an HTTPS demo link, transcript and term days. | The plan shows as published; the revision number rises. | `select code, status, price_minor, price_currency_code, checkout_published, checkout_term_days, control_revision, cardinality(checkout_features) features from billing.plans order by code;` |
| 3 | Save the bank instructions (bank, account holder, account number, branch, note). | Saved without error. | `select bank is not null bank_present, (select jsonb_agg(k order by k) from jsonb_object_keys(bank) k) keys from billing.subscription_checkout_settings;` and `select event_type, occurred_at from billing.subscription_checkout_events order by occurred_at desc limit 3;` |
| 4 | In the customer or desktop app, sign up as the buyer with the controlled mailbox, open Subscriptions and request the email code. | "Verify your purchase email" appears; a code arrives within a minute. | `select count(*) verified_buyers from billing.subscription_verified_buyers;` (still 0) |
| 5 | Enter the code. | Email marked verified; the plan catalogue appears. | `select count(*) verified_buyers from billing.subscription_verified_buyers;` (now 1) |
| 6 | Select the published plan and enter an organization name. | Quote shows plan, LKR price, the bank details, the reserved username and a 7-day deadline. Repeating the request returns the same order. | `select id, kind, status, plan_code, price_minor, term_days, seats, username, expires_at, bank is not null bank_snapshot from billing.subscription_checkout_orders order by created_at desc limit 3;` |
| 7 | As the buyer, submit the bank reference `SYN-001`. | Status "under review". | `select status, transfer_reference from billing.subscription_checkout_orders order by created_at desc limit 1;` and Q-events below. |
| 8 | **Mismatch.** In J Panel open the order, choose "Verify payment", enter a different reference (or a different amount) and confirm. | An error is shown; the order stays under review; no organization is created. | `select status, tenant_id from billing.subscription_checkout_orders order by created_at desc limit 1;` and `select count(*) tenants from core.tenants;` (0) |
| 9 | **Reject.** Choose "Reject or record exception" with a reason of at least five characters. | Order shows "Payment rejected" with the reason; the buyer sees it and can resubmit. Resubmit `SYN-001` to return to review. | `select status, decision_reason, exception_reason from billing.subscription_checkout_orders order by created_at desc limit 1;` |
| 10 | **Match.** Verify with reference `SYN-001`, the exact plan price and a bank time between order creation and the deadline. | "Payment verified." Order is paid; an organization exists. | Q-tenant and Q-job below. |
| 11 | **Duplicate reference.** With a second buyer (new controlled address) place a second order, submit `SYN-001` and try to verify it. | Refused; no second organization. | `select count(*) tenants from core.tenants;` (1) and `select count(*) refs from billing.subscription_payment_references;` (1) |
| 12 | Wait for the scheduler (about a minute). | The mailbox receives "Your Jentra OS administrator sign-in" with username and a temporary password valid 24 hours. J Panel shows the order with handover "sent" and attempts 1, without any credential. | Q-job, Q-admin and Q-cron below. |
| 13 | Sign in to the Admin desktop app as that username with the temporary password. | Forced password change; after it the workspace opens (MFA enrolment is required for the owner role). The temporary password no longer works. | Q-admin below and `select event_type, occurred_at from audit.events where event_type like 'organization.administrator%' order by occurred_at desc limit 5;` |
| 14 | **Failed delivery and reissue.** Put a wrong value in `JENTRA_IDENTITY_RESEND_API_KEY`, pay a third order (new buyer, reference `SYN-003`), wait. Then restore the key and, in J Panel, choose "Reissue credentials" (or use the buyer's "Request new temporary password"). | First the order shows handover "failed" with `mail_rejected`; after reissue a new email arrives, the earlier temporary password is dead, and there is still one membership. | Q-job (generation changed, attempts reset, `reissue_requested_at` set), `select count(*) memberships from core.memberships where tenant_id = '<tenant>';` (1), `select count(*) payloads from billing.subscription_handover_payloads;` (0 after sending). |
| 15 | **Renewal.** As the first Admin or the original buyer, open Subscriptions, "Renew plan", submit reference `SYN-004`; in J Panel verify it. | A renewal order is paid; the term end moves forward by the plan term; no new handover job. | `select kind, status, term_ends_at from billing.subscription_checkout_orders where kind = 'renewal'; select current_period_ends_at from billing.tenant_subscriptions;` |
| 16 | Optional: publish a plan priced at 0 and order it. | The order is paid at once and the handover job starts. | Q-order. |

The 7-day expiry and a late bank report cannot be walked in a day; they are covered by `supabase/tests/subscription_checkout.assertions.mjs`.

Reusable evidence queries (no credentials, no ciphertext, no tokens):

```sql
-- Q-events
select event_type, order_id, occurred_at from billing.subscription_checkout_events order by occurred_at desc limit 10;
-- Q-tenant
select t.id, t.status, s.plan_code, s.status sub_status, s.seats, s.current_period_ends_at,
  (select count(*) from core.legal_entities e where e.tenant_id = t.id) entities,
  (select count(*) from core.branches b where b.tenant_id = t.id) branches,
  (select count(*) from core.roles r where r.tenant_id = t.id and r.code = 'tenant_owner') owner_role
from core.tenants t left join billing.tenant_subscriptions s on s.tenant_id = t.id order by t.created_at desc limit 3;
-- Q-job
select order_id, status, attempts, last_error, credential_expires_at, next_attempt_at, reissue_requested_at,
  sent_message_id is not null as accepted_by_mail_provider, user_id is not null as admin_created, updated_at
from billing.subscription_handover_jobs order by updated_at desc;
-- Q-admin
select username, must_change_password, handover_sent_at, temporary_password_expires_at, password_changed_at
from core.organization_administrator_logins;
-- Q-cron
select jobid, status, left(return_message, 120) message, start_time from cron.job_run_details order by start_time desc limit 5;
select status_code, error_msg, created from net._http_response order by created desc limit 5;
-- Q-order
select id, kind, status, plan_code, price_minor, username, tenant_id, paid_at, term_ends_at
from billing.subscription_checkout_orders order by created_at desc limit 5;
```

## 4. Owner walkthrough — hosted Employee and Field Sales apps

Run these after step 13, when the organization and its Admin exist. Employee is `apps/jentra_employee` 0.5.1+10; Sales is
`apps/jentra_sales` 0.1.5+6. Both read only public project settings from an ignored configuration file (see each app's README).
Sales additionally needs `FIELD_SALES_CANDIDATE_ENABLED=true` in that file, otherwise it stays in the offline preview.

| Step | Owner action | Expected result | Evidence SELECT |
|---|---|---|---|
| E1 | As the Admin, create one employee with a controlled personal work email, and give it company access. | Employee record exists. | `select id, tenant_id, display_name, created_at from people.employees order by created_at desc limit 3;` |
| E2 | Sign in to the Employee app with that email; accept the proposed employee link. | Home opens for the exact company and branch; a second company is not offered. | `select count(*) memberships from core.memberships where status = 'active';` |
| E3 | Submit a leave request and an attendance request. | Both appear in the app and in the Admin's review queue; the app shows the backend result, not a local draft. | `select status, created_at from people.leave_requests order by created_at desc limit 3;` and `select count(*) from employee_self.attendance_requests;` |
| E4 | Open an HR case from the app, then reply as HR in the Admin app. | Messages flow both ways. | `select status from employee_self.cases order by created_at desc limit 3;` and `select count(*) from employee_self.case_messages;` |
| E5 | Publish one document to the employee; open it in the app. | Document opens; a ticket binding is recorded. | `select count(*) from employee_self.document_publications;` and `select count(*) from employee_self.document_ticket_bindings;` |
| E6 | Allow notifications in the app. | Device registered. Push is delivered only after the owner schedules `employee-push-dispatch` (not in place today). | `select count(*) from employee_push.devices;` |
| F1 | Admin grants the Field Sales permissions to one rep, assigns two customers, and sets a price policy. | The rep appears with a portfolio. | `select count(*) from field_sales.principals; select count(*) from field_sales.assignments;` |
| F2 | Sign in to the Sales app as the rep. | Today, Customers and Visits show only the assigned customers; an unassigned customer is not visible. | `select rep_id, count(*) customers from field_sales.assignments group by 1;` |
| F3 | Plan, check in to, and complete a visit, once with location allowed and once refused. | Visit recorded; location stored only when allowed. | `select rep_id, checked_in_at, created_at, updated_at from field_sales.visits order by created_at desc limit 3;` |
| F4 | Submit an order request with a discount. | Request is queued for company review; the Admin approves it on the desktop. | `select rep_id, created_at from field_sales.order_requests order by created_at desc limit 3;` |
| F5 | Customer email confirmation and delivery acknowledgement. | Needs `field-sales-mail` scheduled and a `field_sales.mail_policies` row; today neither exists, so expect the request to queue without mail. | `select count(*) jobs from field_sales.mail_jobs; select count(*) policies from field_sales.mail_policies;` |

## 5. What stays open

- Secrets cannot be read from SQL, so S1 is established only when step 5 or step 12 delivers mail.
- Nothing here proves device delivery, load, or the 7-day expiry.
- After the walkthrough, take the G8 and G14 decisions, and decide whether G1 needs an operator call.
