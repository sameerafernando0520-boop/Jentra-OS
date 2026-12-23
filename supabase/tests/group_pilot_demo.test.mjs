// One demo group throughout, two companies and a separate owner of another group.
// All data lives in an isolated transaction. Session claims stand in for Auth.
// Only the test fixture provisions identities, opening activity and master data.
import assert from "node:assert/strict";
import test from "node:test";
import {
  allowLegacySelfServiceFixtures, applySqlFiles, openIsolatedDatabase, pendingInstall,
} from "./isolated_database.mjs";
import { runGroupDemo } from "./group_pilot_demo.assertions.mjs";

test("delegated group work, payment handoff and reports share one demo dataset",
  { timeout: 600_000 }, async t => {
    const { migrations, candidates, tracked, pending } = await pendingInstall();
    const db = await openIsolatedDatabase();
    try {
      await applySqlFiles(db, [...tracked.map(name => [name, migrations]), ...pending.map(name => [name, candidates])]);
      await db.exec("begin");
      await allowLegacySelfServiceFixtures(db);
      const result = await runGroupDemo(db);
      // Force deferred journal and workflow checks before discarding the demo.
      await db.exec("reset role; set constraints all immediate; rollback");
      const { rows } = await db.query("select count(*)::int as remaining from core.tenants where slug in ('pilot-group','other-group')");
      assert.equal(rows[0].remaining, 0);
      t.diagnostic(JSON.stringify({ demo: "group", ...result, rolledBack: true }));
    } finally {
      await db.close();
    }
  });
