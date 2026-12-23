// No connection parameters are accepted. Run on a disposable PostgreSQL 17
// cluster so two different backends can really wait for one another's locks.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { randomBytes, randomUUID } from "node:crypto";
import { lstat, mkdtemp, rm, unlink, writeFile } from "node:fs/promises";
import { createServer } from "node:net";
import { dirname, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { fileURLToPath } from "node:url";
import pg from "../../build/pilot-db-runtime/node_modules/pg/lib/index.js";
import {
  allowLegacySelfServiceFixtures, applySqlFiles, bootstrapIsolatedRoles, pendingInstall,
} from "../../supabase/tests/isolated_database.mjs";

const host = "127.0.0.1";
const runtime = fileURLToPath(new URL("../../build/pilot-db-runtime", import.meta.url));
const bin = join(runtime, "node_modules", "@embedded-postgres", "windows-x64", "native", "bin");
const password = randomBytes(32).toString("hex");
const clients = new Set();

function execute(name, args) {
  // A background server on Windows can inherit open pipe handles from pg_ctl.
  // Send server logs to the temporary file and keep those handles private.
  const result = spawnSync(join(bin, name + ".exe"), args, {
    cwd: runtime, windowsHide: true, shell: false, encoding: "utf8", timeout: 90000,
    stdio: name === "pg_ctl" ? "ignore" : "pipe",
  });
  if (result.error) throw result.error;
  if (result.status !== 0) throw Error(name + " failed " + (result.stderr ?? "").slice(-800));
  return result.stdout;
}

async function unusedPort() {
  const probe = createServer();
  await new Promise((resolve, reject) => probe.on("error", reject).listen(0, host, resolve));
  const { port } = probe.address();
  await new Promise(resolve => probe.close(resolve));
  return port;
}

async function connect(port) {
  const client = new pg.Client({
    host, port, database: "postgres", user: "postgres", password, ssl: false,
    connectionTimeoutMillis: 10000, statement_timeout: 30000, application_name: "jentra-local-pilot",
  });
  await client.connect();
  clients.add(client);
  return {
    pid: client.processID,
    query: (sql, params) => client.query(sql, params),
    exec: async sql => {
      const result = await client.query(sql);
      return Array.isArray(result) ? result : [result];
    },
  };
}

async function asActor(db, user, session) {
  await db.exec("begin");
  await db.query("select set_config('request.jwt.claims',$1,true)", [JSON.stringify({
    sub: user, role: "authenticated", session_id: session, aal: "aal2",
    amr: [{ method: "totp", timestamp: Math.floor(Date.now() / 1000) }],
  })]);
  await db.exec("set local role authenticated");
}

async function waitsFor(db, waiting, holding) {
  for (let i = 0; i < 80; i++) {
    const { rows } = await db.query("select $1::integer = any(pg_blocking_pids($2)) as blocked", [holding.pid, waiting.pid]);
    if (rows[0].blocked) return true;
    await delay(50);
  }
  return false;
}

async function checkRace(db, port, context) {
  const {tenant, entity, branch, proposalId, proposalVersion, recorder, recorderSession,
    limitManager, limitManagerSession, policyVersion} = context;
  const ids = [tenant, entity, branch];
  // Publish the prepared fixture only inside this temporary cluster.
  await db.exec("commit");
  const policy = await connect(port);
  const payment = await connect(port);
  const changeLimit = () => policy.query(
    "select api.payment_policy_command($1,$2,$3,$4,$5,now(),$6,$7) as result",
    [...ids, randomUUID(), randomUUID(), {
      id: entity, policy_action: "company", maximum: "6000", reason: "Synthetic concurrency check",
    }, policyVersion]);
  const post = () => payment.query(
    "select api.post_supplier_payment($1,$2,$3,$4,$5,now(),$6,$7)",
    [...ids, randomUUID(), randomUUID(), {document_id: proposalId, reference: "DEMO-RACE"}, proposalVersion])
    .then(() => ({ posted: true }), error => ({ code: error.code, message: error.message }));

  // Posting locks its proposal first. A limit change that starts at that
  // moment must wait for the payment, not deadlock with it.
  await asActor(payment, recorder, recorderSession);
  await payment.exec("reset role");
  await payment.query("select id from procurement.payment_proposals where id=$1 for update", [proposalId]);
  await payment.exec("set local role authenticated");
  await asActor(policy, limitManager, limitManagerSession);
  const waitingChange = changeLimit()
    .then(() => ({ changed: true }), error => ({ code: error.code, message: error.message }));
  const changeWaited = await waitsFor(db, policy, payment);
  const first = await post();
  await payment.exec("rollback");
  const second = await waitingChange;
  await policy.exec("rollback");
  assert.ok(changeWaited, "The limit change never waited on the payment. Result " + JSON.stringify(second));
  assert.deepEqual([first, second], [{ posted: true }, { changed: true }]);
  console.log("A limit change waited for a payment that had already started, without a deadlock.");

  await asActor(policy, limitManager, limitManagerSession);
  await asActor(payment, recorder, recorderSession);
  const changed = await changeLimit();
  const posting = post();
  const blocked = await waitsFor(db, payment, policy);
  await policy.exec("commit");
  const outcome = await posting;
  await payment.exec("rollback");
  assert.ok(blocked, "Payment never waited on the limit change. Result " + JSON.stringify(outcome));
  assert.deepEqual(outcome, {code:"55000", message:"HEAD_OFFICE_APPROVAL_REQUIRED"});
  const { rows } = await db.query(
    "select status, (select count(*)::int from procurement.supplier_payments where proposal_id=$1) as posted " +
    "from procurement.payment_proposals where id=$1", [proposalId]);
  assert.deepEqual(rows, [{status:"approved", posted:0}]);
  console.log("Concurrent posting waited for the lower limit and stopped before any payment was recorded.");
  await db.exec("begin");
  return changed.rows[0].result;
}

async function run() {
  assert.equal(process.argv.length, 2, "No target or database arguments are accepted.");
  assert.equal(process.platform, "win32");
  const version = execute("postgres", ["--version"]).trim();
  assert.match(version, /PostgreSQL\) 17\./);
  const directory = await mkdtemp(join(runtime, "demo-"));
  const data = join(directory, "data");
  const port = await unusedPort();
  let started = false;
  try {
    const bootstrap = join(directory, "bootstrap");
    await writeFile(bootstrap, password + "\n", {mode: 0o600, flag: "wx"});
    try {
      execute("initdb", ["-D",data,"-U","postgres","-A","scram-sha-256","--pwfile=" + bootstrap,
        "--no-sync","--locale=C","--encoding=UTF8"]);
    } finally {
      await unlink(bootstrap);
    }
    execute("pg_ctl", ["-D",data,"-l",join(directory, "server.log"),"-w","-o",
      "-h " + host + " -p " + port + " -c shared_buffers=24MB -c max_connections=12 -c jit=off","start"]);
    started = true;
    const db = await connect(port);
    const { rows } = await db.query("select current_setting('data_directory') as location");
    assert.equal(rows[0].location.replaceAll("\\","/").toLowerCase(),data.replaceAll("\\","/").toLowerCase());
    await bootstrapIsolatedRoles(db);
    const { tracked, pending, migrations, candidates } = await pendingInstall();
    await applySqlFiles(db, [...tracked.map(file => [file, migrations]), ...pending.map(file => [file, candidates])]);
    console.log(version + " loaded " + tracked.length + " tracked and " + pending.length + " pending files.");
    const { runGroupDemo } = await import("../../supabase/tests/group_pilot_demo.assertions.mjs");
    let tested = false;
    await db.exec("begin");
    await allowLegacySelfServiceFixtures(db);
    const summary = await runGroupDemo(db, {beforeLimitChange: async context => {
      const response = await checkRace(db, port, context);
      tested = true;
      return response;
    }});
    await db.exec("reset role; set constraints all immediate; rollback");
    assert.ok(tested, "Did not reach the concurrent payment.");
    console.log(JSON.stringify(summary));
    console.log("PASS. Concurrent payment and multi-company demo completed.");
  } catch (error) {
    // Report this first. Stopping the server can also fail and hide it.
    console.error("FAILED.", error.code ?? error.name, error.message);
    throw error;
  } finally {
    await Promise.allSettled([...clients].map(client => client.end()));
    if (started) execute("pg_ctl", ["-D",data,"-m","fast","-w","stop"]);
    if (dirname(directory) === runtime && !(await lstat(directory)).isSymbolicLink()) {
      await rm(directory, { recursive: true, maxRetries: 4 });
    }
  }
}

run().catch(error => {
  console.error(error.code ?? error.name, error.message, error.cause?.message ?? "");
  process.exitCode = 1;
});
