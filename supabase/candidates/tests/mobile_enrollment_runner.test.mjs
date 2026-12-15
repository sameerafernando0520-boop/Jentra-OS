// Applies the tracked migrations (the installed mobile enrollment copy among them) and every pending candidate in order, then
// runs the mobile enrollment exercise in a rolled-back transaction.
// No hosted database, credentials or account is touched.
import test from 'node:test';
import assert from 'node:assert/strict';
import {allowLegacySelfServiceFixtures,applySqlFiles,openIsolatedDatabase,pendingInstall} from '../../tests/isolated_database.mjs';
import {exercise} from './mobile_enrollment.test.mjs';

test('mobile enrollment: shared login, submissions, review, branch scope, sign-in and revocation',async()=>{
 const {migrations,candidates,tracked,pending,installed}=await pendingInstall();
 assert.ok(installed.includes('20261211090000_mobile_enrollment.sql'),'The mobile enrollment candidate is installed.');
 const db=await openIsolatedDatabase();
 try{
  await applySqlFiles(db,[...tracked.map(name=>[name,migrations]),...pending.map(name=>[name,candidates])]);
  await allowLegacySelfServiceFixtures(db);
  const checks=[];
  await db.exec('begin');
  try{await exercise(db,checks);}
  finally{await db.exec('rollback');}
  assert.ok(checks.length>=80,'Mobile enrollment checks ran: '+checks.length);
 }finally{await db.close();}
});
