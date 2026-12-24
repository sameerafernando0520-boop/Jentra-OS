# Jentra group pilot

Use this rehearsal alongside the [seven department checks](../acceptance/README.md), [phone cases](pilot-cases.md) and [release gate](../release-gate.md). Technical results on synthetic records cannot establish acceptance by staff. The release owner records those outcomes separately.

The [local verification record](../../verification/group-pilot/README.md) shows the observed results, timing samples, corrected issues and remaining field checks.

## Test organization

Use the same release revision for Desktop, Employee and Sales. Start with disposable test data and simulated email, bank, payroll, push and delivery services. Use individual test identities and multifactor authentication for decisions. Never attach a password, signed photo link, token, personal record or bank slip to a test report.

| Context | Test data | Expected access |
| --- | --- | --- |
| Demo Group | Trading and Services, each with Branch A and Branch B | The administrator manages delegations and shared enrollment credentials. |
| Reporting reviewer | Company-level `finance.view` for Trading and Services. Add `finance.balances.view` separately. | Compare both companies and read their saved accounts. Do not give the reviewer preparation, approval or export rights. |
| Department manager | All Trading locations and only Services Branch A, then Branch A of each company | See both companies' Branch A tasks separately. Removing one grant leaves the other intact. |
| Finance | Separate preparer, local approver, recorder, policy administrator and named head-office reviewer | Check current authority at each action. A group administrator acting alone cannot make a head-office decision. |
| Other Group | Separate test tenant, manager and Branch A | No sharing of tasks, names, financial reports, files, enrollment requests or device access. |

Use August 2026 for the saved-report examples and the current company date for settlement tests. Preserve the entered amount, original currency and accounting values. The isolated suites bootstrap disposable actors with generated IDs and synthetic sessions. No shared credentials or external test account are needed.

## Backend and release order

1. Export the intended project's migration ledger and match versions **and** names against this checkout. Use the [first release runbook](../first-release-runbook.md) for separately approved prerequisites. Keep the payroll, tax and opening balance approvals separate.
2. Rehearse on a copy and compare location grants, pending proposals, reserved bills, credits, journals and private file visibility. The settlement change checks the exact installed routine bodies and stops on drift. Keep the original functions and the reviewed candidate versions with the rehearsal.
3. Evaluate the following **pending** candidates in order. All six have been on the development project since 24 December 2026 ([installation record](../../verification/dev-install-20261224/installation-record.json)). They remain pending for production. Never reapply a file recorded in the ledger or treat a successful local test as permission to change a hosted database.

| File under `supabase/candidates` | Verification |
| --- | --- |
| `20261221000100_settlement_business_dates.sql` | Local date across midnight and month end, tomorrow refused, locked periods and payroll exceptions intact |
| `20261221000200_supplier_payment_policy.sql` | Grants, submitted conversion, net proposal, lowered limits, bank evidence, retries and journal |
| `20261221000300_manager_locations.sql` | Old locations preserved, additional grants scoped, revocation and paged task list |
| `20261221000400_group_reporting.sql` | Workspace and branch capabilities, read-only statements, dated balances, denied branch-only access |
| `20261221000500_enrollment_review.sql` | Scoped requests and roster, expired private access and revoked device |
| `20261221000600_asset_sources.sql` | One eligible posted stock opening or purchase receipt, one inventory reduction, one asset |

4. Use a reviewed local history file containing only `projectRef` (the project identifier) and `installed` (an array of exact installed SQL filenames, including prerequisites). Save as plain UTF-8 JSON. The offline feature check compares the identifier with the public configuration and verifies required filenames. It cannot authenticate that file or inspect hosted objects. An owner must compare it with the actual ledger. Record any version mapping before preparing a build. The development release setting for organization controls also requires this history.
5. Pass `-BackendHistory <file>` and the applicable switches below to the existing build scripts. The public connection file remains restricted. Preserve the signed app identifier, signer, artifact hash, revision, build number, environment and effective features. Test both the default build and each selected combination.

| Script | Explicit switches |
| --- | --- |
| `tools/desktop-release/build.ps1` | `-EnableOrganizationControl` for locations, reports, payment controls and phone review. Enable Sales features separately. |
| `scripts/employee/build_production_release.ps1` | `-EnableMobileEnrollment` |
| `scripts/sales/build_production_release.ps1` | `-EnableFieldSales` before `-EnableMobileEnrollment` or `-EnableOrderConfirmation`. Delivery also needs `-EnableDeliveryConfirmation` and order confirmation. |

Desktop supports the same three Sales switches. The Android feature checks use Node.js. The feature list is recorded in the release manifest. Keep the approved project check, key location rules, signer verification and separate device acceptance. A feature flag controls presentation. Authorization and posting checks must hold for earlier clients as well.

## Role and payment rehearsal

- Compare grants before and after migrating an existing department appointment. Choose locations deliberately. An HR account scoped to a whole company is broader than a single branch. Keep that identity separate from restricted appointments. Check all additional roles when testing revocation.
- Open the command centre. Select Branch A in each company, compare available commands and follow a pending item. Keep an open draft, interrupt a switch, change users and confirm that old results disappear. Check first, middle and final pages of 1,001 tasks. Record first load, search, page change, lost connection, retry, slowest observed request and number of requests.
- In Company & access, grant the named head-office reviewer `finance.payments.review` on a dedicated non-system group role. Grant `finance.payments.policy` for group setup and `finance.payments.limit` for company limits only to authorized identities. Test removal before final posting.
- Before activating the group rule, Finance confirms the currency, rate source, policy owner, independent reviewers and bank evidence. Check all outstanding proposals including approved, sent and missing-rate cases. Keep an unconfigured organization on the existing local workflow until Finance explicitly activates its rule.
- For the synthetic example set the maximum to LKR 300 and the Services limit to LKR 250. Verify that Services cannot raise its limit above the group maximum. Select bills for 260 and 100. With 60 applied credit, Trading stays local. With 59.99 applied, the net 300.01 requires head office after local approval. Services requires review for both. Unused credit must not reduce the amount. Use the credit allocation workflow for a fully offset amount.
- In a separate scenario, use LKR 6,000 and an approved 310 LKR per USD. USD 20 yields LKR 6,200 regardless of the company's accounting currency. Confirm that a changed rate leaves the submitted comparison intact. A missing rate must stop progress until Finance resolves it.
- Lower the limit while proposals are at each stage. Verify that the current rule reaches all outstanding proposals and keeps valid decisions on unchanged details. Reconcile a transfer already sent without sending it again. Retry a completed command and reconcile the same receipt, one bank movement and one balanced journal. Recheck after permissions change. A purchase order, payroll run, stock adjustment and leave decision follow their own workflows.
- Compare the saved August income statement with its account source. Expected revenue, expense and profit for the report fixture are 50, 20 and 30. A missing snapshot stays missing. Test different period starts, separate currencies and a branch-only reviewer. Only display balances with complete company coverage, grouped by transaction currency at the cutoff.
- Follow procurement through receipt and payment, project time and expenses through billing, and service parts through billing. For capitalization choose an eligible intact stock source. Verify quantity and carrying value leave inventory once. A reserved, mixed, tracked or partly consumed balance requires separate review and cannot be silently capitalized.
- In both mobile apps verify enrollment, photo purpose, manager review, return, rejection, correction, revocation and re-enrollment. Use the [12 phone cases](pilot-cases.md) for the physical run. Reconcile a Sales order, confirmation, delivery, invoice and receipt. Confirm a private Employee leave draft stays local until submission and payroll totals match the bank result.
- Complete period close and independent reopening, then repeat the denied operations after revocation. Run [recovery](../backup-restore-rehearsal.md) to a separate target, including all five private collections. Record elapsed time, last recoverable change and checks of file hashes, role visibility, sign-in and scheduled jobs.

## Repeatable local checks

Run from the repository root after restoring the locked Flutter dependencies. The isolated database tools need PGlite and the pinned pgTAP 1.3.4 template as configured in CI. Use `JENTRA_PGLITE_MODULE` and `JENTRA_PGTAP_SOURCE` for caches outside the checkout. Set `FLUTTER_ROOT` to the Flutter SDK directory for browser tests.

```powershell
node --test --test-concurrency=1 supabase/tests/*.test.mjs
node --test --test-concurrency=1 tools/release-rehearsal/*.test.mjs
node --test tools/desktop-release/prepare.test.mjs
node tools/desktop-web/test-storage.mjs
& ./scripts/android/pilot_features_test.ps1
& ./scripts/employee/tests/release_configuration_test.ps1
& ./scripts/employee/tests/release_artifact_provenance_test.ps1
```

For the opening balance restore, install the pinned PGlite package under `build/launch-validation-runtime` as in CI and run `node tools/accounting-cutover/rehearse.mjs`. This runner uses that exact local directory. For queue and report measurements, set `JENTRA_PILOT_TIMINGS=1` for the department and first-period tests. Each operation produces five sequential reads with median and maximum milliseconds.

Run `flutter test --no-pub -r expanded` from each app and Flutter package, and `dart test` in the domain package. Repeat the relevant desktop suites with the organization switch enabled. Use the isolated fixtures for enrollment, workflow and posting checks. Record skipped suites and reruns alongside failures.

## Decision record

| Role | Task and location | Expected and observed result | Time, errors and assistance | Impact and owner | Fix revision and retest |
| --- | --- | --- | --- | --- | --- |
| | | | | | |

The recorder captures unprompted task completion, keyboard navigation, focus on return, screen reader output, large text, narrow widths, dark mode, offline retries and language issues. The original role repeats each correction. Finance owns missed approvals and reconciliation differences. Operations owns queue delays, repeated commands, failed jobs, email, push and photo cleanup. The release lead owns installer checks and recovery. Record owners and dates in the department forms.

Stop expansion for unauthorized visibility, a missed decision, duplicate posting, data loss, an unexplained balance or a failed restore. Pause affected writes, preserve evidence and reconcile posted history before switching clients. Restore into a separate environment and compare changes before any cutover. Resume only after affected cases and dependent workflows pass, all seven owners sign and the release lead records the decision.
