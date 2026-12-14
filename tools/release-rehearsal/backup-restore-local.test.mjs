// Checks the parts of the backup and restore rehearsal that run without
// Docker: config rewriting, guards, manifests, and the fixture and RLS probe
// SQL against the real schema in PGlite. The end-to-end run needs two local
// Supabase stacks and is run by the owner (docs/release/backup-restore-rehearsal.md).
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { applySqlFiles, openIsolatedDatabase, pendingInstall } from "../../supabase/tests/isolated_database.mjs";
import {
  compareManifests, fixtureObject, fixtureSql, fixtureUsers, isLocalUrl, probeProblems, probeTables,
  restoreConfig, RESTORE_PROJECT_ID,
} from "./backup-restore-local.mjs";
import { FINGERPRINT_QUERY, FINGERPRINT_SETUP, rlsProbeSql } from "./fingerprint.mjs";

test("the restore stack gets its own project id and ports, no functions and no seed", async () => {
  const source = await readFile(new URL("../../supabase/config.toml", import.meta.url), "utf8");
  const config = restoreConfig(source);
  assert.match(config, new RegExp(`^project_id = "${RESTORE_PROJECT_ID}"$`, "m"));
  assert.match(config, /^port = 55321$/m);
  assert.match(config, /^port = 55322$/m);
  assert.match(config, /^shadow_port = 55320$/m);
  assert.doesNotMatch(config, /^port = 5432\d$/m);
  assert.doesNotMatch(config, /\[functions\./);
  assert.match(config, /\[db\.seed\]\n(?:#.*\n)*enabled = false/);
  assert.match(config, /\[auth\]/);
});

test("only local addresses pass the guard", () => {
  assert.equal(isLocalUrl("http://127.0.0.1:54321"), true);
  assert.equal(isLocalUrl("http://localhost:55321"), true);
  assert.equal(isLocalUrl("https://abcdefghijklmnop.supabase.co"), false);
  assert.equal(isLocalUrl("not a url"), false);
});

test("fixture objects match the bucket type and manifests compare by content", () => {
  const photo = fixtureObject("jentra-enrollment-photos", ["image/jpeg"], "run");
  assert.equal(photo.type, "image/jpeg");
  assert.deepEqual([...photo.bytes.subarray(0, 3)], [0xff, 0xd8, 0xff]);
  assert.match(photo.path, /^rehearsal\/run\/[0-9a-f-]{36}\.jpg$/);
  assert.equal(fixtureObject("jentra-hr-private", null, "run").type, "application/pdf");
  assert.deepEqual(compareManifests({ "b/x": "1", "b/y": "2" }, { "b/x": "1", "b/y": "3", "b/z": "4" }),
    ["b/y: content differs", "b/z: only after restore"]);
  assert.deepEqual(probeProblems([{ user: "u", "core.tenants": 2 }]), ["u sees 2 organizations"]);
});

test("fixture SQL builds two organizations and RLS keeps each owner to their own",
  { timeout: 10 * 60 * 1000 }, async () => {
    const { migrations, tracked } = await pendingInstall();
    const db = await openIsolatedDatabase();
    await applySqlFiles(db, tracked.map(name => [name, migrations]));
    const sql = fixtureSql();
    await db.exec(sql);
    await db.exec(sql); // idempotent
    const { rows: [{ count }] } = await db.query(
      "select count(*)::int as count from core.tenants where slug = any($1)", [fixtureUsers.map(user => user.slug)]);
    assert.equal(count, 2);
    await db.exec(FINGERPRINT_SETUP);
    const { rows: [{ fingerprint }] } = await db.query(FINGERPRINT_QUERY);
    assert.equal(fingerprint.tables["core.tenants"].rows, 2);
    assert.equal(fingerprint.tables["auth.users"].rows, 2);
    const probe = (await db.exec(rlsProbeSql(fixtureUsers.map(user => user.id), probeTables)))
      .flatMap(result => result.rows ?? []).map(row => row.probe);
    assert.equal(probe.length, 2);
    assert.deepEqual(probeProblems(probe), [], JSON.stringify(probe));
    for (const row of probe) assert.ok(Number(row["core.memberships"]) >= 1, JSON.stringify(row));
    await db.close();
  });
