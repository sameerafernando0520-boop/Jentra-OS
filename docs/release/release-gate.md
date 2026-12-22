# Release gate

One release commit, one checklist. Every artifact below must come from the **same commit**, and the
record names it. Nothing is built or pushed from local `main`.

| | |
|---|---|
| Release commit (40 characters) | |
| Release branch / tag | |
| Gate run by / date | |

## 1. CI on the release commit

The `Jentra OS CI` workflow on the release commit is green, every job:

| Job | Result | Run URL |
|---|---|---|
| Format, analyze, and test (includes the migration rehearsal and backup fixture tests) | | |
| Desktop tests and goldens (Windows) | | |
| Employee Android release compilation (development identity) | | |
| Sales Android release compilation (development identity) | | |
| Migrations, lint, and pgTAP | | |
| Secret scan | | |
| Windows release build | | |

Check: `gh run list --workflow "Jentra OS CI" --commit <release commit>` shows one successful run.

## 2. Windows installer

| Check | Evidence |
|---|---|
| Built from the release commit with `tools/desktop-release/build.ps1` and `native-installer.ps1` (production public configuration; see `tools/desktop-release/README.md`) | installer file name and SHA-256 |
| `tools/desktop-release/verify_installation.ps1` passes for this installer (update, corruption refusal, rollback) | output |
| Signed, if a code-signing certificate is in place; otherwise recorded as unsigned | signature check |
| Opens against the production project (sign-in page shows the production project) | screenshot |

## 3. Employee and Sales APKs

| Check | Employee | Sales |
|---|---|---|
| Built from the release commit, ARM64 release | file name, SHA-256 | file name, SHA-256 |
| `SUPABASE_URL` and publishable key are the production project's (runbook B2, section 9) | `release-manifest.json` shows `"environment": "production"` and the production ref (runbook 9.2) | `prepare-config.mjs --environment production` output names the production ref (runbook 9.3) |
| Enrollment flag as the release decides (`JENTRA_MOBILE_ENROLLMENT_CANDIDATE`) | | |
| Signing identity (Employee production key per `docs/development/employee-release-signing.md`; Sales has only the development identity, runbook B4) | | |
| Installed and opened on a pilot phone (pilot S1) | | |

### Employee and Sales web, if hosted for this release

| Check | Employee | Sales |
|---|---|---|
| Built from the release commit with the production public config (runbook 9.5, 9.4) | build folder | build folder |
| Staged with `--environment production --project-ref <production ref>` (runbook 9.5, 9.6) | `release-manifest.json` shows `"environment": "production"` and `"supabaseProjectRef": "<production ref>"` | `public-manifest.json` shows the same |
| Staged `firebase.json` CSP `connect-src` is exactly `'self' https://<production ref>.supabase.co wss://<production ref>.supabase.co` | | |
| Hosted page sends that CSP (Sales: `tools/sales-web/verify-hosting.mjs` checks it) | | |

### Sales Android signing

| Check | Evidence |
|---|---|
| Sales store build made with `scripts/sales/build_production_release.ps1`, identity `com.jentra.sales` (runbook, Sales Android signing) | `release-manifest.json` |
| Upload certificate SHA-256 in the manifest equals the one recorded at key generation and registered in Play App Signing | fingerprint |
| CI step "Check Sales release signing refuses missing values and the debug key" passed on the release commit | run link |
| Keystore and password stay outside the repository; `git status` shows nothing new | |

## 4. Migration rehearsal

| Check | Evidence |
|---|---|
| Approved candidate list for this release (file `approved-candidates.txt`, one name per line) | list |
| Isolated rehearsal on the release commit: `node tools/release-rehearsal/migration-rehearsal.mjs --candidates-file approved-candidates.txt` | report, `ok: true`, `commit` = release commit |
| Local-stack rehearsal: same command with `--local-stack` | report, `ok: true` |
| `candidatesNeedingNewVersion` handled (runbook step 3.5) | versions used |
| After the production install: ledger export checked with `--ledger` | `externalLedger.ok: true` |
| Wave 5 decision recorded (runbook B1). Off in production, or `20261215095000_wave5_project_url.sql` installed with `jentra_project_url` set (step 3.7) | decision |
| [Group pilot](pilot/group-rehearsal.md) feature manifests match the approved project and installed migration history. Enable and disable paths tested on installed packages | manifests and results |

## 5. Backup and restore

| Check | Evidence |
|---|---|
| Local rehearsal: `node tools/release-rehearsal/backup-restore-local.mjs` on the release commit with the approved candidates | report, `ok: true`, zero differences, buckets listed include every private bucket of the release |
| Hosted drill H1–H8 on production ([backup-restore-rehearsal.md](backup-restore-rehearsal.md)) | fingerprint comparison output, object counts per bucket, throwaway project deleted |

## 6. Release

| Check | Evidence |
|---|---|
| Production install record committed ([template](install-record-template.json)) | path |
| Pilot cases C1–C12 pass ([pilot-cases.md](pilot/pilot-cases.md)) | filled file |
| Department acceptance signed, including the first Finance close, the Payroll bank reconciliation and a Sales mobile order through delivery and invoice ([acceptance](acceptance/README.md)) | signed files |
| Release to the one pilot organization first; iPhone follows in the next phase | date |

## Gate decision

| Decision | Name | Date |
|---|---|---|
| Release / hold | | |
