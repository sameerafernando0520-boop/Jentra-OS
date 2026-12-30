# First release runbook: production project

The owner runs every step. Nothing here was run by a development session: no hosted project was
created or changed while this runbook was written. Each step says what to check before moving on.

Markers:

- **[MONEY]** costs money or starts billing.
- **[IRREVERSIBLE]** cannot be undone, or can only be undone by deleting the project.

Work from a worktree on the release commit (never local `main`). Record each step in a new install
record copied from [`install-record-template.json`](install-record-template.json).

## 0. Before you start (blockers found while writing this runbook)

| # | Blocker | What to do |
|---|---|---|
| B1 | Resolved by candidate #9, `20261215095000_wave5_project_url.sql`: `api.wave5_edge_control` and `intelligence_control.edge_schedule_tick` no longer use the development URL that `20261009120000_wave5_supabase_runtime.sql` and `20261009123000_wave5_supabase_schedule.sql` wrote into them. They read each project's own base URL from the Vault secret `jentra_project_url` and stop with `PROJECT_URL_UNAVAILABLE` when it is missing or malformed. | Install candidate #9 with the secret set first (step 3.7). Until it is installed on production, keep Wave 5 off there: no `edge_authorities` row and no Wave 5 cron jobs. The [release gate](release-gate.md) records which. |
| B2 | Resolved: the Sales app no longer defaults `SUPABASE_URL` to the development project (`apps/jentra_sales/lib/src/sales_configuration.dart`). Like the Employee app, a build without `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`, or with a key for another project, runs the unconfigured preview and connects to no project. Development builds use `apps/jentra_sales/config/development.json`. | Build production Sales apps with the production project's dart-defines (names only): `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`. Sales feature flags stay off unless the release decides otherwise: `FIELD_SALES_CANDIDATE_ENABLED`, `FIELD_SALES_EMAIL_CONFIRMATION_ENABLED`, `FIELD_SALES_DELIVERY_CONFIRMATION_ENABLED`. Never pass `config/development.json` to a production build. Check the built app points at production. |
| B3 | Resolved (owner decision, 2026-12-14): `20261213092000_sales_legal_entity_business_date` is approved as built. "Today" is the entity's own date (Asia/Colombo), not UTC. Payroll run, correction and correction-settlement journals and their reversals are exempt from the future-date check and stay within the open fiscal period; payroll cash settlements cannot be dated ahead. This answers PR #50, finding 1. | Installed on dev on 15 December 2026 as candidate 12 (dev version `20261215032424`). |
| B4 | Resolved: the Sales app has the production identity `com.jentra.sales`, signed only with the owner's upload key (`apps/jentra_sales/android/app/build.gradle.kts`). Development builds stay `com.jentra.sales.dev` with the debug key. A release build that names no identity, misses a signing value or names the debug key stops; CI checks this. | Create the upload key and build as in [Sales Android signing](#sales-android-signing). A sideloaded pilot APK can still use the development identity. |
| B5 | Resolved (owner decision, 2026-12-14): Employee self-service writes keep requiring an AAL2 session. An enrolled phone signs in at AAL1. The first change shows the Employee app's authenticator panel: the employee sets up an authenticator app once, then enters a code. The session becomes AAL2 and "Check saved request" sends the same request again. Covered by `supabase/candidates/tests/mobile_enrollment.test.mjs` and `apps/jentra_employee/test/employee_self_service_ui_test.dart`. | Tell pilot employees to install an authenticator app. Try the flow once on a real enrolled phone before the pilot. |
| B6 | PR #45 shows `20261201120000_identity_tables_force_rls.sql` as deleted only because it branched before the candidate was added. It is not a decision to drop it. | Installed on dev on 15 December 2026 (dev version `20261214233353`). |
| B7 | Resolved: the Sales and Employee web Hosting configs are templates (`tools/sales-web/firebase.template.json`, `tools/employee-web/firebase.template.json`). The stage commands write `firebase.json` for the environment they are given: the CSP `connect-src` allows only `https://<ref>.supabase.co` and `wss://<ref>.supabase.co` of that project, never a wildcard. Production needs `--project-ref` and refuses the development ref; staging also refuses a build compiled for another project. Development output is unchanged. | Stage production web builds with `--environment production --project-ref <production ref>` (steps 9.5 and 9.6). The J Panel web build (`tools/desktop-web`) is still development-only and is not part of this release. |

## 1. Project settings and region

| Step | Action | Check |
|---|---|---|
| 1.1 **[MONEY]** | In the Supabase organization, create the project `jentra-production`. Choose the paid plan the backups need (daily backups; point-in-time recovery is a paid add-on). | The new project ref is different from `xpdoufauvrbdmxgngetv`. Write it in the install record. |
| 1.2 **[IRREVERSIBLE]** | Region: Asia Pacific (Mumbai, `ap-south-1`), the closest to Sri Lanka. The region cannot change later. | Settings → General shows the region. |
| 1.3 | Generate the database password in a password manager. Never paste it into a file in the repo, a chat or a ticket. | Stored in the password manager only. |
| 1.4 | Settings → Database: enable SSL enforcement. Add network restrictions if the admin machines have fixed addresses. | Dashboard shows both. |
| 1.5 | API settings: exposed schemas `api, graphql_public`; extra search path `api, extensions`; max rows 1000 (same as `supabase/config.toml`). | Dashboard shows the same values. |
| 1.6 | Database → Extensions: enable `pg_cron` and `pg_net` (needed by `20261009123000_wave5_supabase_schedule.sql` and the schedulers in step 6). | `select extname from pg_extension where extname in ('pg_cron','pg_net');` returns both. |

## 2. Auth settings, including MFA

| Step | Action | Check |
|---|---|---|
| 2.1 | Site URL: the production web address of the Admin app. Redirect allow list: only the production web origins and the desktop and mobile callback URLs. No `127.0.0.1` or development hosts. | `node tools/auth-readiness/read-current.mjs` (read-only, needs `SUPABASE_ACCESS_TOKEN` for the production project) shows them. |
| 2.2 | Email sign-in on; anonymous sign-ins off; manual linking off; phone sign-in off. | Same command. |
| 2.3 | Minimum password length 10, required characters lower, upper and digits (as `config.toml`). Secure password change on. Leaked-password protection on, if the plan offers it. | Same command. |
| 2.4 | JWT expiry 3600 s; refresh token rotation on; reuse interval 10 s. | Dashboard. |
| 2.5 | **MFA:** TOTP enrollment and verification on; phone MFA off. The schema requires AAL2 for the owner and administrator roles, J Panel operators and Finance and sensitive HR decisions (`session_mfa_policy`). | Sign in as a test owner without MFA and confirm the app asks for enrollment. |
| 2.6 **[MONEY]** if the provider charges | Custom SMTP with the production sender (see `tools/auth-readiness/README.md`; the App Password goes only into the dashboard). Use the email templates from `docs/development/email-confirmation-setup.md`. | Send one real confirmation to a controlled mailbox. |
| 2.7 | Rate limits: keep the defaults or the `config.toml` values; email sending at least 30 per hour once custom SMTP is set. | Dashboard. |
| 2.8 | Disable new sign-ups if the release keeps self-service organizations off (checkout enforcement on). Staff accounts are created by the Edge functions, not by sign-up. | `read-current.mjs` shows `signupDisabled`. |

## 3. Database: tracked migrations, then approved candidates only

Production's migration ledger must end up equal to `supabase/migrations/` at the release commit,
with no unknown versions.

| Step | Action | Check |
|---|---|---|
| 3.1 | Rehearse first: `node tools/release-rehearsal/migration-rehearsal.mjs --candidates-file approved-candidates.txt` (PGlite) and the same with `--local-stack` on `supabase start`. | Both reports `ok: true`. Attach them. |
| 3.2 | `supabase link --project-ref <production ref>` in the release worktree. **Check the ref twice**: it must not be `xpdoufauvrbdmxgngetv`. | `supabase projects list` marks the linked project. |
| 3.3 | `supabase db push --dry-run`. | It lists every file in `supabase/migrations/` (161 at the time of writing, including the scheduler migration) and nothing else. |
| 3.4 **[IRREVERSIBLE]** | `supabase db push`. | `supabase migration list` shows local and remote equal. Export the ledger (`select version, name from supabase_migrations.schema_migrations order by version`) as JSON and run `node tools/release-rehearsal/migration-rehearsal.mjs --candidates none --ledger ledger.json`: `externalLedger.ok` must be true. |
| 3.5 | For each approved candidate, in the order below: install it on the **development** project first, copy it into `supabase/migrations/` under the version the development ledger gave it (as the 18 November install did; `supabase/candidates/installed_candidates.mjs` then checks the copy), merge that change into the release branch, then `supabase db push` to production. | Both ledgers hold the same version for the candidate. Rerun 3.4's ledger check with the candidate listed. |
| 3.6 | Never install a candidate that is not on the approved list. Never run `supabase db push` from local `main`. | — |
| 3.7 | Before candidate #9 (`20261215095000_wave5_project_url.sql`) installs on a project, the development project included, create that project's Vault secret **`jentra_project_url`** in the SQL editor: `select vault.create_secret('https://<this project ref>.supabase.co', 'jentra_project_url', 'Wave 5 base URL');` (no path, no trailing slash). On the development project the value is its own URL, so Wave 5 behaves as before. Without the secret the candidate still installs, but Wave 5 delivery checks and schedule ticks stop with `PROJECT_URL_UNAVAILABLE`. | After the install: `select intelligence_control.wave5_project_url();` returns this project's URL, and on production it does not contain `xpdoufauvrbdmxgngetv`. |

### Candidates installed on dev on 15 December 2026

Installed on the development project through the Supabase connector, in this order. Each is copied
into `supabase/migrations` under the version the dev ledger gave it, with identical content
(`docs/verification/dev-install-20261215/installation-record.json`). They are tracked migrations now.

| # | Candidate | Dev version | Note |
|---|---|---|---|
| 6 | `20261201120000_identity_tables_force_rls.sql` | `20261214233353` | No behaviour change. See B6. |
| 7 | `20261202090000_department_branch_scope.sql` | `20261214233629` | Two-branch pilot. |
| 8 | `20261211090000_mobile_enrollment.sql` | `20261214234100` | Mobile pilot. Patches `workspace_admin_membership_insert_guard` and `people.require_access` itself, after #7. Its `mobile-enrollment` edge function (v1) and the photo purge job (step 6.2) were deployed on dev the same day; the Vault entry `jentra_enrollment_purge_key` is added by the owner. |
| 12 | `20261213092000_sales_legal_entity_business_date.sql` | `20261215032424` | Approved as built (B3). |
| 13 | `20261214090000_field_mail_order_current_qualifier.sql` | `20261215032432` | Fixes order-confirmation mail claims broken by the 18 November install. |

### Candidates installed on dev on 16 December 2026

Installed on the development project through the Supabase connector, each approved by name by the
owner, ahead of the professional payroll and tax reviews
(`docs/verification/dev-install-20261216/installation-record.json`). Unlike the 15 December
candidates they are **not** copied into `supabase/migrations`: step 3.4's `supabase db push` applies
every tracked migration, so the copies are made only when those reviews approve them for production
(step 3.5). Until then they stay in `supabase/candidates`, and the dev ledger holds versions the
repository does not track. #14 and #9 followed the same evening, once the owner had added the Vault
secrets `jentra_project_url` and `jentra_enrollment_purge_key`, then #10 and #11 (dev held no
company books; the F2 sign-off still gates real opening balances and production). None is copied.
All nine stay in the pending list below for production.

| # | Candidate | Dev version | Note |
|---|---|---|---|
| 1 | `20261215090000_lk_statutory_payroll.sql` | `20261216180540` | Production after professional payroll review (EPF, ETF, APIT). |
| 2 | `20261215091000_lk_statutory_returns.sql` | `20261216181314` | With #1. |
| 3 | `20261215092000_lk_vat_workpaper.sql` | `20261216181449` | Production after professional tax review. |
| 4 | `20261215093000_lk_sscl_workpaper.sql` | `20261216181806` | Production after professional tax review. |
| 5 | `20261215094000_lk_wht_schedule.sql` | `20261216182014` | Production after professional tax review. |
| 14 | `20261215094500_lk_tax_guard_public_execute.sql` | `20261216184749` | With #3–#5. |
| 9 | `20261215095000_wave5_project_url.sql` | `20261216184938` | Dev keeps its own URL in Vault; Wave 5 there behaves as before. |
| 10 | `20261215100000_finance_opening_import.sql` | `20261216185953` | Schema and permissions only; no opening batch exists. Real balances after F2. |
| 11 | `20261215101000_finance_opening_reversal.sql` | `20261216190236` | With #10. |

### Candidates installed on dev on 24 December 2026

Installed on the development project through the Supabase connector, each approved by name by the
owner (`docs/verification/dev-install-20261224/installation-record.json`). Like the 16 December
candidates they are **not** copied into `supabase/migrations` until each is approved for production
(step 3.5), and all six stay in the pending list below. They need no Vault secret or Edge Function.

| # | Candidate | Dev version | Note |
|---|---|---|---|
| 15 | `20261221000100_settlement_business_dates.sql` | `20261224041126` | Changes 19 existing routines; stops if any of them is not the reviewed text. |
| 16 | `20261221000200_supplier_payment_policy.sql` | `20261224043503` | No limit applies until a group sets one. |
| 17 | `20261221000300_manager_locations.sql` | `20261224051628` | Needs #16. |
| 18 | `20261221000400_group_reporting.sql` | `20261224051710` | Needs #16. |
| 19 | `20261221000500_enrollment_review.sql` | `20261224051732` | Mobile pilot. |
| 20 | `20261221000600_asset_sources.sql` | `20261224051833` | Changes 4 existing asset routines; stops if any of them is not the reviewed text. |

### Candidate installed on dev on 30 December 2026

Installed on the development project through the Supabase connector, approved by the owner
(`docs/verification/dev-install-20261230/installation-record.json`). It is **not** copied into
`supabase/migrations` until it is approved for production (step 3.5), and it stays in the pending
list below. It needs no Vault secret or Edge Function.

| # | Candidate | Dev version | Note |
|---|---|---|---|
| 21 | `20261230100000_sales_list_access.sql` | `20261230111330` | Changes one attribute of one function. |

### Pending candidates, in install order

The rehearsal applies them in this order, which is version order. Every pending candidate is newer
than the newest tracked migration, so the CLI accepts each in its own position.

| # | Candidate | From | Status and condition |
|---|---|---|---|
| 1 | `20261215090000_lk_statutory_payroll.sql` | base (#44) | On dev since 16 December. Production after professional payroll review (EPF, ETF, APIT). |
| 2 | `20261215091000_lk_statutory_returns.sql` | base (#44) | On dev since 16 December. With #1. |
| 3 | `20261215092000_lk_vat_workpaper.sql` | base (#44) | On dev since 16 December. Production after professional tax review. |
| 4 | `20261215093000_lk_sscl_workpaper.sql` | base (#44) | On dev since 16 December. Production after professional tax review. |
| 5 | `20261215094000_lk_wht_schedule.sql` | base (#44) | On dev since 16 December. Production after professional tax review. |
| 14 | `20261215094500_lk_tax_guard_public_execute.sql` | PR #68 | On dev since 16 December. Removes PUBLIC execute from the three LK tax guard trigger functions of #3–#5 (Wave 2 security suite). Install right after #5. |
| 9 | `20261215095000_wave5_project_url.sql` | Wave 5 project URL PR | On dev since 16 December. Set the Vault secret `jentra_project_url` first (step 3.7). Needed before Wave 5 is switched on in production; resolves B1. |
| 10 | `20261215100000_finance_opening_import.sql` | base (#44) | On dev since 16 December. Production needs the opening AR/AP reconciliation sign-off (Finance acceptance F2). |
| 11 | `20261215101000_finance_opening_reversal.sql` | base (#44) | On dev since 16 December. Install with #10. |
| 15 | `20261221000100_settlement_business_dates.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. |
| 16 | `20261221000200_supplier_payment_policy.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. Finance chooses the limits. |
| 17 | `20261221000300_manager_locations.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. Install after #16. |
| 18 | `20261221000400_group_reporting.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. Install after #16. |
| 19 | `20261221000500_enrollment_review.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. |
| 20 | `20261221000600_asset_sources.sql` | PR #69 | On dev since 24 December. Production needs the owner's approval. |
| 21 | `20261230100000_sales_list_access.sql` | PR #73 | On dev since 30 December. Production needs the owner's approval. Runs the exact-number helper behind 33 list views as its owner, so the lists open on a new connection. Changes no grant or row security. |

#15–#20 install without #1–#5, #9–#11 and #14 (`tools/release-rehearsal/group-pilot.test.mjs`).

PRs #45, #46 and #50 add no candidates.

## 4. Storage buckets and policies

The migrations create the buckets and their policies. Do not create them by hand.

| Bucket | Created by | Public | Holds |
|---|---|---|---|
| `jentra-hr-private` | Wave 4 private HR migration | no | HR documents |
| `jentra-project-expense-private` | expense evidence migration | no | expense and reimbursement evidence |
| `jentra-assurance-evidence` | assurance migration | no | audit and assurance evidence |
| `jentra-organization-archives` | organization lifecycle | no | encrypted organization archives |
| `jentra-enrollment-photos` | candidate #8 | no | enrollment photos (2 MiB, JPEG only) |

| Step | Action | Check |
|---|---|---|
| 4.1 | After step 3, list buckets. | `select id, public, file_size_limit, allowed_mime_types from storage.buckets order by id;` shows the table above, every bucket `public = false`. |
| 4.2 | Check the policies are the repository's. | `node tools/release-rehearsal/fingerprint.mjs > fingerprint.sql`, run it on production with psql, compare `policySha` with the `--local-stack` rehearsal's fingerprint of the same commit and candidates (`--compare`). |
| 4.3 | Project file size limit: 50 MiB (as `config.toml`). | Dashboard → Storage settings. |

## 5. Edge functions

Deploy from the release worktree: `supabase functions deploy <slug> --project-ref <production ref>`.
`verifyJwt` comes from `supabase/config.toml`; check it after each deploy in the dashboard or with
`supabase functions list`. Secret **names** only below; set values with
`supabase secrets set --project-ref <ref> NAME=...` from a terminal, never from a file in the repo.
`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided by the platform.

| Function | verifyJwt | Secrets it reads | Deploy for the first release? |
|---|---|---|---|
| `org-identity` | false | `JENTRA_IDENTITY_CODE_SECRET`, `JENTRA_IDENTITY_MAIL_FROM`, `JENTRA_IDENTITY_RESEND_API_KEY`, `JENTRA_STAFF_VERIFY_URL`, `JENTRA_SYSTEM_OWNER_VERIFY_URL` | yes |
| `platform-organization-lifecycle` | false | `JENTRA_ORGANIZATION_ARCHIVE_KEY` (Base64 of 32 random bytes; escrow it), `JENTRA_ORGANIZATION_PURGE_ENABLED` (leave **unset** in production) | yes |
| `subscription-handover` | false | `JENTRA_SUBSCRIPTION_HANDOVER_KEY`, `JENTRA_SUBSCRIPTION_HANDOVER_SECRET` (32–256 characters), `JENTRA_IDENTITY_MAIL_FROM`, `JENTRA_IDENTITY_RESEND_API_KEY` | yes |
| `workspace-staff` | false | platform values only | yes |
| `field-sales-mail` | false | `FIELD_SALES_MAIL_ENABLED`, `FIELD_SALES_MAIL_PROVIDER_KEYS`, `FIELD_SALES_MAIL_SECRET_KEYS`, `FIELD_SALES_MAIL_SCHEDULER_SECRET`, `FIELD_SALES_MAIL_DATABASE_KEY_NAME`, `FIELD_SALES_MAIL_TENANT_IDS`, `SUPABASE_SECRET_KEYS` | yes, if customer confirmation email is in the pilot |
| `employee-push-dispatch` | false | `EMPLOYEE_PUSH_DISPATCH_SECRET`, `EMPLOYEE_PUSH_FIREBASE_PROJECT_ID`, `EMPLOYEE_PUSH_GOOGLE_CLIENT_EMAIL`, `EMPLOYEE_PUSH_GOOGLE_PRIVATE_KEY` | yes, if push is in the pilot |
| `people-private-documents` | true | platform values only | yes |
| `people-private-purge` | false | `JENTRA_HR_WORKER_ARTIFACT_SHA256` | yes |
| `expense-private-documents` | true | platform values only | yes |
| `expense-private-purge` | false | `JENTRA_EXPENSE_WORKER_ARTIFACT_SHA256` | yes |
| `assurance-evidence-verify` | false (checks the session inside) | platform values only | yes |
| `assurance-evidence-download` | false (checks the session inside) | platform values only | yes |
| `mobile-enrollment` | false | platform values only | only with candidate #8 |
| `wave5-runtime`, `wave5-receiver` | — | — | **no** for the first release; only after candidate #9 and step 3.7 (B1) |

Check after deploying: `supabase functions list --project-ref <ref>` shows each slug with the
verifyJwt above; `supabase secrets list --project-ref <ref>` shows the names above (values are not
shown). Record slug, version and verifyJwt in the install record.

## 6. Schedulers

| Step | Action | Check |
|---|---|---|
| 6.1 | **`subscription-handover`.** Add the Vault entries `jentra_subscription_handover_secret` (same value as the Edge secret) and `jentra_subscription_handover_url` (`https://<production ref>.supabase.co/functions/v1/subscription-handover`), then run the `cron.schedule('jentra-subscription-handover', '* * * * *', ...)` from [`docs/development/subscription-handover.md`](../development/subscription-handover.md). | `select jobname, schedule, active from cron.job;` shows it active. `select name from vault.secrets where name like 'jentra_subscription_handover%';` shows both names. A test order's handover job reaches `sent` (Phase 1 walkthrough step 12). |
| 6.2 | **Enrollment photo purge** (with candidate #8). Add Vault entries `jentra_enrollment_purge_url` (`https://<production ref>.supabase.co/functions/v1/mobile-enrollment`) and `jentra_enrollment_purge_key` (the service role key), then schedule an hourly call (each call deletes at most 50 photos): `select cron.schedule('jentra-enrollment-photo-purge', '15 * * * *', $job$ select net.http_post(url := (select decrypted_secret from vault.decrypted_secrets where name = 'jentra_enrollment_purge_url'), headers := jsonb_build_object('content-type', 'application/json', 'authorization', 'Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'jentra_enrollment_purge_key')), body := '{"operation":"purge"}'::jsonb, timeout_milliseconds := 60000); $job$);` | `cron.job` shows it active. After an hour, `select status_code from net._http_response order by created desc limit 5;` shows 200. A returned test request older than 30 days has no photo left. |
| 6.3 | Mail and push workers, if deployed: schedule as their candidate notes describe (`field-sales-rollout-candidate-20261103.md`, `employee-push-candidate.md`). | `cron.job` lists only the jobs you meant to add. |
| 6.4 | Turn checkout on only when bank details and a priced plan exist: `update billing.subscription_checkout_settings set enabled = true where singleton;` | Phase 1 walkthrough step S3 query. |

## 7. J Panel operator account (internal only)

J Panel is the internal operator control panel. It is never shown to customers. The operator is
`jentra.system1@gmail.com`.

| Step | Action | Check |
|---|---|---|
| 7.1 | Authentication → Users → Add user: `jentra.system1@gmail.com`, with a strong password from the password manager; confirm the email. | The user exists once. |
| 7.2 **[IRREVERSIBLE in effect: grants platform control]** | In the SQL editor: `insert into intelligence_control.operators (actor_id, active, organization_manage) select id, true, true from auth.users where email = 'jentra.system1@gmail.com';` Add `health_read` or `grant_manage` only if the release needs them. Nothing else grants operator rights, and no organization owner can. | `select actor_id, active, organization_manage, health_read, grant_manage from intelligence_control.operators;` shows exactly one row. |
| 7.3 | Sign in to the J Panel build (`tools/admin-release/build.ps1`, production configuration) and enroll TOTP. Store the recovery in the password manager. | J Panel opens only after the second step. |
| 7.4 | Set a recovery address in J Panel's operator profile. | `api.platform_operator_identity_profile` shows it verified. |
| 7.5 | Do not distribute the J Panel build outside the operator's machine. | — |

## 8. Install record and backup

| Step | Action | Check |
|---|---|---|
| 8.1 | Fill `install-record-template.json` as `docs/verification/prod-install-<yyyymmdd>/installation-record.json`: ledger before and after, md5 of each installed statement (`select version, name, md5(array_to_string(statements, ';')) from supabase_migrations.schema_migrations`), Edge functions with version and verifyJwt, secret names, cron jobs, buckets, operator row and what was not established. | The record is committed on a branch and reviewed. |
| 8.2 **[MONEY]** for the throwaway project | Run the hosted backup and restore drill in [backup-restore-rehearsal.md](backup-restore-rehearsal.md#hosted-equivalent-owner-on-production) before the first pilot user. | Zero differences. |
| 8.3 | Build the apps for the production project (section 9), then run the [release gate](release-gate.md). | Every box ticked. |

## 9. App builds for the production project

Both release scripts need the target named every time: there is no default project. Production
also needs the production ref and a public config file for it. They refuse the development
project's URL, ref and publishable key for production, any URL other than
`https://<production ref>.supabase.co`, and `service_role` and `sb_secret_` keys. Errors print a
code, never a value.

Each public config file holds exactly two values and stays out of git (`.env.*` is ignored):

```json
{
  "SUPABASE_URL": "https://<production ref>.supabase.co",
  "SUPABASE_PUBLISHABLE_KEY": "<production publishable key, sb_publishable_...>"
}
```

| Step | Action | Check |
|---|---|---|
| 9.1 | Write the file above for the Employee app as `apps/jentra_employee/.env.employee-production.json` and for Sales as `.env.sales-production.json` at the repository root. Take both values from the production project's API settings. | Neither file shows in `git status`. |
| 9.2 | Employee AAB and ARM64 APK, signed with the owner's release key, from the repository root: `powershell -NoProfile -ExecutionPolicy Bypass -File scripts/employee/build_production_release.ps1 -Environment production -ProjectRef <production ref> -ConfigurationFile .env.employee-production.json` (a relative `-ConfigurationFile` is read from `apps/jentra_employee`). | `release-manifest.json` in the new `apps/jentra_employee/build/deliverables/` folder shows `"environment": "production"` and `"supabaseProjectRef": "<production ref>"`. |
| 9.3 | Sales public config, from the repository root: `node tools/sales-release/prepare-config.mjs --environment production --project-ref <production ref> --input .env.sales-production.json` | It prints `Prepared allowlisted production public client configuration for <production ref>` and writes `build/sales-release/public-client.json`. |
| 9.4 | Sales web build: the `flutter build web` command in [`tools/sales-web/README.md`](../../tools/sales-web/README.md), which reads `build/sales-release/public-client.json`. The Sales APK can use the same file: `flutter build apk --release --no-pub --target-platform=android-arm64 --dart-define-from-file=../../build/sales-release/public-client.json` in `apps/jentra_sales` (development identity, B4). | `build/sales-release/public-client.json` names `<production ref>`. |
| 9.5 | Employee web, if hosted: in `apps/jentra_employee`, `flutter build web --release --no-pub --csp --no-web-resources-cdn --base-href=/ --dart-define-from-file=.env.employee-production.json`; then from the repository root `node tools/employee-web/prepare.mjs stage apps/jentra_employee/build/web --environment production --project-ref <production ref>`. | It prints `"environment":"production"` and `"projectRef":"<production ref>"`. The new `release-manifest.json` shows the same, and `firebase.json` beside it allows only `https://<production ref>.supabase.co` and `wss://<production ref>.supabase.co`. |
| 9.6 | Sales web, if hosted: after 9.4, from the repository root `node tools/sales-web/stage.mjs build/sales-release/hosting-<name> build/sales-release/web-<name> dist/<Sales release folder> --environment production --project-ref <production ref>`. | It prints `"environment":"production"`. `public-manifest.json` shows `"supabaseProjectRef": "<production ref>"` and `firebase.json` allows only that project. |

The stage commands only write local folders. Hosting a staged folder (the preview wrappers in
`tools/employee-web/README.md` and `tools/sales-web/README.md`, then any live promotion) is a
separate owner step and needs the production Firebase site decided first.

Development builds name development explicitly: `-Environment development` (default config file
`.env.employee-development.json`) and `--environment development` (default input
`.env.production.json`, or `--input apps/jentra_sales/config/development.json`). The web stage
commands take `--environment development` with no ref.

## Sales Android signing

The production identity is `com.jentra.sales`; debug, profile and development builds stay `com.jentra.sales.dev`.
A release build must name its identity: `jentraDevelopmentRelease=true` (debug key, development identity) or
`jentraProductionSigning=true` (your upload key). A production build stops when a signing value is missing, names the
Android debug key or points inside the repository. It never falls back to the debug key. No development session created
or holds a Sales key. Placeholders are in `<ANGLE_BRACKETS>`.

| Step | Action | Check |
|---|---|---|
| S.1 | Generate the upload keystore with the JDK `keytool`, outside the repo: `keytool -genkeypair -keystore <PRIVATE_DIR>\jentra-sales-upload.p12 -storetype PKCS12 -alias jentra-sales -keyalg RSA -keysize 3072 -sigalg SHA256withRSA -validity 10000 -dname "CN=Jentra Sales Upload"`. It asks for the password: keep it in the password manager only. | `keytool -list -v -keystore <PRIVATE_DIR>\jentra-sales-upload.p12 -alias jentra-sales` prints the SHA-256 fingerprint. Write it in the install record. |
| S.2 | Keep the keystore outside the repo (for example `%USERPROFILE%\.jentra\signing\sales`), with an encrypted copy on a private backup drive. Never commit it. | `git status` shows nothing new; `.gitignore` already refuses `*.p12`, `*.jks`, `*.keystore` and `key.properties`. |
| S.3 | Signing values Gradle reads (names only): `JENTRA_SALES_KEYSTORE` (keystore path), `JENTRA_SALES_KEY_ALIAS` (`jentra-sales`), `JENTRA_SALES_SIGNING_PASSWORD` (PKCS12 uses one password for the store and the key). The build script sets them for its one Gradle run and asks for the password. Set them yourself only for a manual build, in that shell only. | Never written to a file. |
| S.4 **[IRREVERSIBLE]** | Play Console: create the app with package `com.jentra.sales` and enrol in Play App Signing (Google keeps the app signing key; you upload with this upload key). | Play Console → App integrity shows an upload certificate SHA-256 equal to S.1. |
| S.5 | Build: `./scripts/sales/build_production_release.ps1 -ConfigurationFile <PROD_CONFIG_JSON> -ProductionProjectRef <PROD_REF> -KeystorePath <PRIVATE_DIR>\jentra-sales-upload.p12 -CertificateSha256 <UPLOAD_SHA256>`. The configuration holds only the production `SUPABASE_URL` and `SUPABASE_PUBLISHABLE_KEY`; the script refuses the development project. | `apps/jentra_sales/build/deliverables/sales-<VERSION>+<BUILD>/release-manifest.json` lists the AAB and ARM64 APK; the script checked package, version, signer, ABI and alignment. Uploading to Play stays a separate manual step. |

## Rollback

Before the first pilot user, the cleanest rollback is to delete the production project and start again
**[IRREVERSIBLE]**. After pilot data exists, restore from the latest backup to a new project (step 8.2
procedure) and point the apps at it; do not delete data by hand.
