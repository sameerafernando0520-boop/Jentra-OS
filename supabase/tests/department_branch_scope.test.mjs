// Applies the tracked migrations and every uninstalled candidate in order,
// then runs only the department branch scope assertions (Phase 2).
// No hosted database, credentials or account is touched.
import assert from "node:assert/strict";
import { allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall } from "./isolated_database.mjs";
import { testDepartmentBranchScope } from "./department_branch_scope.assertions.mjs";

const { migrations, candidates, tracked, pending } = await pendingInstall();
assert.ok(pending.includes("20261202090000_department_branch_scope.sql"), "The branch scope candidate is pending.");
const db = await openIsolatedDatabase();
try {
  await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
  await allowLegacySelfServiceFixtures(db);
  await testDepartmentBranchScope(db);
} finally {
  await db.close();
}
