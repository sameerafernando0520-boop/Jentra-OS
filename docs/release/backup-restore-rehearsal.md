# Backup and restore rehearsal

Release gate item: a backup of the release database restores to a fresh database with the same rows,
the same RLS and the same private files. This page covers the local rehearsal (no account, no cost)
and the hosted equivalent the owner runs on production.

A database dump never contains Storage files. Enrollment photos, HR documents, project expense
evidence, assurance evidence and organization archives live in Storage buckets and are backed up and
restored separately. Both procedures below cover them.

## What is compared

[`tools/release-rehearsal/fingerprint.mjs`](../../tools/release-rehearsal/fingerprint.mjs) produces one
JSON fingerprint per database:

- row count of every application table, plus `auth.users`, `auth.identities`, `storage.buckets` and
  `storage.objects`;
- RLS enabled and FORCE RLS per table;
- a hash of every RLS policy (including Storage policies) and of every function's grants;
- the functions `anon` can execute, for review.

The rehearsals also compare:

- the migration ledger (`supabase_migrations.schema_migrations`). A restore without it would make the
  next `supabase db push` try to apply every migration again;
- what each test user can see through RLS: each user must see exactly one organization, their own;
- the SHA-256 of every test object in every private bucket.

## Local rehearsal (owner or developer machine)

Needs Docker, the Supabase CLI and `psql` on PATH. Contacts only `127.0.0.1`. It is not run in CI
(no Docker there for two stacks) and was not run when it was written (no Docker on that machine).
CI runs its tests: the restore config, the local-address guard, the object manifests, and the fixture
and RLS probe SQL against the real schema in PGlite
([`backup-restore-local.test.mjs`](../../tools/release-rehearsal/backup-restore-local.test.mjs)).

1. Check out the release commit in a worktree (never local `main`).
2. `supabase start`
3. Rehearse the migration on the stack, with the owner-approved candidate list (one file name per line):

   ```powershell
   node tools/release-rehearsal/migration-rehearsal.mjs --local-stack --candidates-file approved-candidates.txt --report build/release-rehearsal/migration-report-local.json
   ```

4. Run the backup and restore rehearsal:

   ```powershell
   node tools/release-rehearsal/backup-restore-local.mjs --report build/release-rehearsal/backup-restore-report.json
   ```

   It:
   - adds two test organizations (`rehearsal-org-a`, `rehearsal-org-b`), each owned by its own user;
   - uploads two objects to every Jentra private bucket that exists;
   - fingerprints the stack;
   - dumps roles, schema, data and the migration ledger with `supabase db dump --local`;
   - starts a second, empty stack (`Jentra_OS_restore`, every port + 1000) in
     `build/release-rehearsal/restore-stack`;
   - restores with `psql`: roles, schema, then data with `session_replication_role = replica`;
   - copies the object bytes through the Storage API;
   - fingerprints the restored stack, compares the two, then stops the second stack and deletes the dumps.

   Pass `--keep` to keep the dumps and the second stack for inspection. The dumps contain password
   hashes; they stay under `build/` (ignored by git) and must not be copied elsewhere.

5. Attach both reports to the release record. `PASS` with zero differences is the gate.

The `jentra-enrollment-photos` bucket exists only once the mobile enrollment candidate (PR #48) is
installed. If enrollment is part of the release, the report's `buckets` must list it.

## Hosted equivalent (owner, on production)

Supabase's own backups are the first line. The rehearsal proves the team can restore without them.

| Step | Action | Notes |
|---|---|---|
| H1 | Check the plan's backup setting in the dashboard (Database → Backups). | Daily backups need a paid plan. Point-in-time recovery is a paid add-on. **Costs money.** |
| H2 | Before the first pilot user and before every install, take a logical dump from a trusted machine: `supabase db dump --db-url "<production connection string>" --role-only -f roles.sql`, then without `--role-only` to `schema.sql`, then `--data-only --use-copy` to `data.sql`, then `--data-only --use-copy -s supabase_migrations` to `ledger.sql`. | The connection string is a secret; type it in the terminal, never into a file in the repo. Store the dumps encrypted, outside the repo. |
| H3 | Back up Storage: copy every object of the five private buckets to encrypted storage you control (Storage S3 protocol with an S3 access key, or the Storage API with the service key). | Database backups do not include Storage files. |
| H4 | Fingerprint production: `node tools/release-rehearsal/fingerprint.mjs > fingerprint.sql`, then `psql "<production connection string>" -X -q -At -f fingerprint.sql > before.json`. | Reads only; its helper function lives in the session's temporary schema. |
| H5 | Create a throwaway restore project in the same region. | **Costs money** while it exists. |
| H6 | Restore into it: `psql --single-transaction -v ON_ERROR_STOP=1 -f roles.sql -f schema.sql -c "set session_replication_role = replica" -f data.sql "<restore connection string>"`, then load `ledger.sql` into `supabase_migrations.schema_migrations`. Copy the Storage objects into the same buckets. | The restore project's Auth, Storage and Edge settings are not part of the dump. Copy them by hand only if the drill needs sign-in. |
| H7 | Fingerprint the restore project the same way (`after.json`) and compare: `node tools/release-rehearsal/fingerprint.mjs --compare before.json after.json`. Compare object counts and SHA-256 per bucket. | Zero differences is the gate. |
| H8 | Delete the restore project and every local copy of the dumps that is not the encrypted backup. | **Irreversible.** Check the project ref twice before deleting: it must be the throwaway project, never production. |

Record H1–H8 in the release record (`docs/release/install-record-template.json`, `backupRestore`).

### Not in a database dump

Restore these by hand on a replacement project, from the runbook, not from the dump:

- Edge Function secrets and Vault secrets (names in the [runbook](first-release-runbook.md#5-edge-functions));
- Auth settings, SMTP, redirect URLs and MFA settings;
- cron jobs created after the migrations (`cron.job` rows created by setup steps). Check them with
  `select jobname, schedule from cron.job;` and recreate them.
