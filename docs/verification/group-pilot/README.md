# Jentra group pilot verification

**Local rehearsal, 21 December 2026.** Engineering tested an uncommitted working tree on `codex/jentra-system-pilot` based on `80bb40e40bacd33e2c257d97a6ea233fef6840d0`. The [pilot runbook](../../release/pilot/group-rehearsal.md) contains the roles, release order and steps to repeat. No production release, staff acceptance or hosted installation is recorded here. The six candidates were installed on the development project on 24 December 2026 ([installation record](../dev-install-20261224/installation-record.json)).

| Local inputs | Version or scope |
| --- | --- |
| Desktop | 0.3.0+2300 on Windows, default configuration and separate organization-control tests |
| Employee | 0.5.1+10 with synthetic identity and private draft tests |
| Sales | 0.1.5+6 with synthetic Field Sales and confirmation tests |
| Runtime | Flutter 3.47.5, Node 24.11.0, PGlite 0.5.12 and the pinned pgTAP 1.3.4 source |
| Data | Disposable users, simulated authenticated sessions, repeated branch names, unrelated groups, LKR and USD records. Each database suite uses its own fixture. |

## Findings and retests

| Original issue or risk | What changed | Observed result |
| --- | --- | --- |
| Finance could be blocked at local midnight | Use the company business date across 19 settlement, inventory and reporting routines. Preserve open-period checks. | The receipt and supplier flows accepted local dates. The midnight and month-end fixture distinguishes Colombo and UTC. Future dates still failed. |
| A manager lost one assignment when gaining another | Store the full set of locations, check overlap and record before and after values. | The branch fixture passed 113 checks, including retaining an unrelated grant on revocation. Legacy clients cannot replace a multi-location assignment. |
| Repeated branch names and a 500-item cutoff made work ambiguous or unreachable | Show company and branch, offer source links where supported and use a stable cursor. | A manager reached 1,001 distinct tasks. Closing an item between pages did not skip another. Revoked locations disappeared from subsequent reads. |
| A lower payment limit could miss an outstanding proposal | Compare net cash in the group currency with the lower limit. Retain valid decisions, the submitted rate and the original bank reference. | With LKR 350 selected, 50 applied stayed local at 300. Applying 49.99 required independent review at 300.01. Rejection, replay, correction and resubmission produced one journal. |
| A foreign or previously sent payment needs special handling | Check approved dated rates and require a reconciliation reason for an already-sent transfer. | Missing rates held proposals. A later rate did not reprice submissions. A revoked reviewer could no longer release a payment. A lost reply recovered the original posting. |
| A branch-only assignment could be mistaken for company reporting rights | Use company-wide statement access and separate balance permission. | The August fixture reconciled 50 revenue, 20 expenses and 30 profit to its source. LKR and USD companies remained separate. Missing data and unequal periods stayed visible. |
| The manager handoff on shared phones was incomplete | Add scoped roster matching and phone review on Desktop. Clear private dialogs when context changes. | The disconnection test exposed duplicate notices. After correction, the private view closed with one notice. Enrollment, Employee leave drafts, payslips and Sales confirmation were exercised with synthetic data. |
| Asset acquisition lacked stock and purchase sources | Offer eligible intact, untracked and unreserved sources. Verify the inventory and accounting movements together. | The purchase fixture moved 300 from inventory to asset cost once and prevented reuse after reversal. Partial, reserved, mixed or tracked balances need separate review. |
| Production builds could omit pilot options | Require explicit feature switches and a matching reviewed history file for the selected features. | Synthetic Windows and Android checks covered disabled features, missing dependencies and the effective compiler arguments. No keys were opened or signed artifacts produced. |

## Application and release checks

| Surface | Recorded result |
| --- | --- |
| Desktop default suite | 2,472 passed on the first complete run, two opening-route tests were disabled by configuration and three screenshot comparisons failed. The 1,440-pixel dashboard moved a status badge to a new line, displacing the queue footer. The same change appeared behind Quick Create. After correcting the header breakpoint, all 113 tests in the five affected and related suites passed against the original dashboard and Quick Create images. |
| Desktop with organization controls enabled | 104 passed, including the minute-by-minute permission refresh, roster review, company comparison, manager assignments, payment preview, posting and asset screens |
| Desktop with opening balances enabled | All 14 passed, including both reversal routes skipped in the default suite. Eight asset snapshots were refreshed for the new source picker and verified in the organization-control run. |
| Employee | 234 passed in the full app run. Ten targeted tests passed after adding the private leave draft case. |
| Sales | 150 passed, including locale switching, navigation and customer and delivery confirmations |
| Browser storage | Four Desktop and ten Employee tests passed in Chrome with the Flutter renderer and the app storage assets |
| Shared packages | 1,367 platform tests, 619 domain tests and 12 design system tests passed. Coverage includes storage, scope changes, accounting contracts, density, large text and the responsive section header. |
| Services and workers | 584 Node tests passed, covering candidate runners, server handlers and workers |
| Release tooling | 65 release preparation tests and 14 synthetic Windows installer checks passed. Both Employee configuration and provenance tests passed. Android argument and manifest checks used synthetic history. |
| Prepared Windows source | A development snapshot prepared with 18 required backend entries, organization controls and all three Sales options enabled. The opening feature stayed off in that snapshot. No application was installed. |
| Static checks | Dart analysis of the 60 changed source and test files reported no issues. |

Suite counts refer to separate runs. Some fixtures and cases run more than once. The full app suite and smaller reruns must not be added together.

## Database and restore evidence

- The combined database and release rehearsal ran 85 tests. The combined installation included 36 previously copied candidates and 15 pending candidates. The five pgTAP harnesses made 368 assertions. The first-period fixture made 1,034 checks including 29 close rehearsal checks. These counts overlap.
- The [development installation record](../dev-install-20261216/installation-record.json) records 166 earlier migrations and nine additional installations. All nine names, statement lengths and recorded checksums matched after normalizing line endings and excluding the final file newline. Their recorded installation versions differ from their candidate filenames. The live ledger was not queried. Do not reapply those nine to an environment where they are present.
- The [separate pilot installation](../../../tools/release-rehearsal/group-pilot.test.mjs) applied only the six new candidates over the tracked baseline. It passed without selecting pending payroll, tax, opening or Wave 5 changes. The full installation and the targeted branch, payment and reporting checks were repeated after the queue optimization.
- A compressed in-memory database archive was restored into a fresh instance. Both owners saw only their own organization. The table counts, access policies, function grants, payment limit and privacy settings of all five buckets matched. The independent accounting restore matched 27 tables after 100 opening and reversal checks. The synthetic archives were discarded.
- PGlite uses simulated Auth and Storage and omits `20261009123000_wave5_supabase_schedule.sql` because it needs pg_cron and pg_net. The test checked bucket definitions. A separate two-stack restore must still verify the actual private object bytes, sign-in and jobs.

## Local timings

Five sequential database reads per case, including JavaScript decoding. The earlier and later runs used the same 1,001-task fixture and a 25-item desktop request. The change grouped identical work-item permission checks within each request. Host load varied. The final page contained a single item.

| Read | Earlier median / slowest (ms) | Revised median / slowest (ms) |
| --- | ---: | ---: |
| First page | 752.62 / 824.12 | 9.54 / 10.65 |
| After 500 items | 344.28 / 420.01 | 16.16 / 23.77 |
| After 1,000 items | 8.86 / 20.92 | 9.47 / 10.74 |
| HR task filter | 385.32 / 555.87 | 9.66 / 19.44 |

The two-company statement query took 5.53 ms median and 7.74 ms maximum. With balance access it took 9.23 ms and 12.07 ms. The saved account source took 3.74 ms and 5.44 ms. These are small synthetic ledgers. The measurements exclude rendering, network latency, cold launch and concurrent reviewers.

## Rerun on 23 December 2026

The work was committed as `094ea5f0` and the test groups that CI runs were repeated on that commit on the same Windows computer. The corrections below follow it, and only the suites they touch were run again. The sections above describe the earlier working tree.

| Found | Cause | Correction and result |
| --- | --- | --- |
| A limit change could cancel a payment being posted at the same moment | The change took the group lock before the proposals. Posting takes them in the other order, so PostgreSQL stopped the payment with `40P01 deadlock detected`. No payment was recorded and Desktop asked for a retry. | `20261221000200` now locks the open proposals first. The native PostgreSQL 17 race failed before the change and passed after it, in both orders. A proposal created in the instant between the two locks can still cause a retry. |
| 42 Sales messages could appear in English for Sinhala and Tamil users | They had no entry in the translation table. Two also carried a reference number, which could never match. | Wording added, with the reference kept. A test now fails when a message a rep can see has none. **A native speaker has not reviewed the wording.** |
| The period close rehearsal failed between 00:00 and 05:30 in Colombo | Its future payment used tomorrow in UTC, which is already today for the company | The test uses the company date. It failed shortly after midnight and passed at 00:24 the same night. The payment rule was correct. |
| The Employee payslip journey failed | After sending the question, the confirmation notice moved the button below the visible area | The test scrolls to the button. The app was not changed. |
| The connected demo was not part of CI | It was missing from the listed files | Added to the combined candidate step. That CI step has not run on GitHub. |

| Suite | On `094ea5f0` | After the corrections |
| --- | --- | --- |
| Desktop default, organization controls, opening balances | 2,475 passed with 2 skipped, 58 passed, 14 passed | Not affected |
| Employee | 236 passed, 1 failed | 237 passed |
| Sales | 151 passed | 153 passed |
| Platform, domain, design system | 1,367, 619 and 12 passed | Not affected |
| Browser storage, Windows installer, Employee and Android script checks | Passed | Not affected |
| Edge, worker and release tooling | 584 passed | The 24 affected tooling tests passed |
| Database suites | 71 of 73 passed. One failed on the date above. The other could not find the pgTAP template. | 73 passed, including 368 pgTAP assertions with the pinned template |
| Release rehearsal | 14 passed | 14 passed |
| Native PostgreSQL race and connected demo | Passed in one order | Passed in both orders |
| Format and analysis | No issues in the workspace | No issues in Sales and Employee |

The native race runs on Windows from `tools/release-rehearsal/native-pilot.mjs` with a temporary PostgreSQL 17 cluster that it removes afterwards. It is not part of CI.

### Android demo

`scripts/android/build_demo.ps1` built x86_64 development packages from the corrected tree: Employee 0.5.1+10 and Sales 0.1.5+6. The script checked both package names, the processor type and the development signatures. They ran on a Pixel 7a emulator with Android 16, with Wi-Fi and mobile data off and synthetic data only.

| App | Observed on the emulator |
| --- | --- |
| Employee | Opened the October payslip, sent a question to HR that carried its calculation reference, and saw the confirmation above the same payslip. Signing out left no pay details on screen, and the demo reopened. |
| Sales, 23 December | The login screen appeared in English and Sinhala, and switching back worked. The session ended before the sample workspace was opened. |
| Sales, 24 December | The same package, with no Sales code changed since it was built, on the same emulator with no network. The sample workspace opened, and Today, Customers, Orders, Catalogue, Visits and Deliveries showed sample data. An order with no customer, no product or a zero quantity was refused. A 12 + 2 item order reviewed at LKR 22,300.00, was saved as a local draft, survived a full close and reopen, warned before discarding a change, and was removed. A visit was completed, the dark appearance worked, and leaving the preview left no sample data on screen. The login screen also appeared in Tamil. |

- The Employee app blocks screenshots by design, so its screens were checked through their accessibility labels. No one has looked at the Employee layout on a device, and the "Synthetic data only" banner did not appear among those labels.
- The computer has 8 GB of memory and was close to full. Android reported unresponsive system apps and one launch took 36 seconds. Nothing here measures speed.
- The Sales sample workspace is in English only. With Tamil selected, the login screen is translated but the sample workspace is not, and none of its screens use the translation table, so Sinhala should behave the same way (not opened). The signed-in company workspace does use the table; it was not opened here, because that needs a company account and a network.
- The Sales screens were checked through their accessibility labels and a colour check, not by eye. No layout review was done.
- An emulator is not a phone. Camera, push messages, screen readers and the [phone cases](../../release/pilot/pilot-cases.md) still need physical devices.

## Before staff rollout

1. The release lead compares the actual ledger and feature manifest, runs CI on a single revision, checks dependencies and secrets, and verifies the signed packages, updates and rollback.
2. Finance confirms group currency, limits, rate source, approval assignments and all opening, tax and payroll decisions. Review outstanding transfers and the preview before enabling the policy. Until configured, the existing local payment workflow applies.
3. Operations rehearses a separate [full restore](../../release/backup-restore-rehearsal.md) and measures recovery time and data loss. Test simultaneous reviewers, interrupted operations, real network conditions, scheduled jobs, mail, push and photo cleanup. Reconcile every pending command and bank result.
4. Run the [phone cases](../../release/pilot/pilot-cases.md) on physical devices and repeat the cross-department journeys with the same group, month and builds. Record actual task completion, assistance, language and screen reader findings in the [decision record](../../release/pilot/group-rehearsal.md#decision-record). All [seven department owners](../../release/acceptance/README.md) must review the results before expansion.
