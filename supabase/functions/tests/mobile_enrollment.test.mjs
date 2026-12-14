import test from 'node:test';
import assert from 'node:assert/strict';
import { createHash, randomUUID } from 'node:crypto';
import { handleMobileEnrollment, purposeNotice } from '../mobile-enrollment/handler.mjs';

const tenant = '20000000-0000-0000-0000-000000000001';
const branch = '30000000-0000-0000-0000-000000000001';
const requestId = '40000000-0000-0000-0000-000000000001';
const challengeId = '50000000-0000-0000-0000-000000000001';
const userId = '60000000-0000-0000-0000-000000000001';
const sessionId = '70000000-0000-0000-0000-000000000001';
const sha = data => createHash('sha256').update(data).digest('hex');
const b64 = bytes => Buffer.from(bytes).toString('base64');
const b64url = value => Buffer.from(value).toString('base64url');
const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000, 7)]);
const jwt = claims => `${b64url('{"alg":"HS256"}')}.${b64url(JSON.stringify(claims))}.sig`;

async function device() {
  const keys = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
  const spki = new Uint8Array(await crypto.subtle.exportKey('spki', keys.publicKey));
  const sign = async message => new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' },
    keys.privateKey, new TextEncoder().encode(message)));
  return { key: b64(spki), fingerprint: sha(spki), sign };
}
// What Android Keystore returns: ASN.1 DER instead of r || s.
function der(p1363) {
  const integer = bytes => {
    let value = Buffer.from(bytes);
    while (value.length > 1 && value[0] === 0 && !(value[1] & 0x80)) value = value.subarray(1);
    if (value[0] & 0x80) value = Buffer.concat([Buffer.from([0]), value]);
    return Buffer.concat([Buffer.from([0x02, value.length]), value]);
  };
  const body = Buffer.concat([integer(p1363.subarray(0, 32)), integer(p1363.subarray(32))]);
  return Buffer.concat([Buffer.from([0x30, body.length]), body]);
}

function fixture(overrides = {}) {
  const calls = [];
  const sqlError = (code, message) => Object.assign(new Error(message), { code });
  const results = {
    mobile_enrollment_verify_login: () => ({ result: 'ok', organization: 'Fixture Org', expires_at: 'later',
      branches: [{ branch_id: branch, branch_name: 'Main' }] }),
    mobile_enrollment_check_ticket: () => ({ tenant_id: tenant, app: 'employee' }),
    mobile_enrollment_submit: () => ({ request_id: requestId, status: 'pending', replay: false, submissions: 1 }),
    mobile_enrollment_status: () => ({ request_id: requestId, status: 'approved', sign_in_ready: true }),
    mobile_enrollment_begin_sign_in: () => ({ challenge_id: challengeId, nonce: 'ab'.repeat(32), expires_at: 'soon' }),
    mobile_enrollment_challenge: () => ({ challenge_id: challengeId, request_id: requestId, nonce: 'ab'.repeat(32), public_key: fixture.key }),
    mobile_enrollment_discard_challenge: () => null,
    mobile_enrollment_complete_sign_in: () => ({ request_id: requestId, tenant_id: tenant, app: 'employee', user_id: null,
      email: 'device.abc@enrollment.jentra.invalid' }),
    mobile_enrollment_bind_identity: args => ({ user_id: args.p_user_id, created: true }),
    mobile_enrollment_bound_session: () => ({ not_after: 'twelve-hours' }),
    mobile_enrollment_purge_claim: () => ['employee/a/b.jpg'],
    mobile_enrollment_purge_complete: args => args.p_paths.length,
    ...overrides,
  };
  const dependencies = {
    rpc: async (name, args) => { calls.push([name, args]); return results[name](args, sqlError); },
    callerRpc: async (authorization, name, args) => { calls.push(['caller', authorization, name, args]); return 'employee/a/b.jpg'; },
    upload: async (path, bytes) => { calls.push(['upload', path, bytes.length]); },
    remove: async paths => { calls.push(['remove', paths]); },
    signedUrl: async (path, seconds) => { calls.push(['signed', path, seconds]); return `https://storage.test/${path}?ttl=${seconds}`; },
    createUser: async attributes => { calls.push(['createUser', attributes]); return { id: userId }; },
    deleteUser: async id => { calls.push(['deleteUser', id]); },
    issueSession: async email => { calls.push(['issueSession', email]);
      return { access_token: jwt({ sub: userId, session_id: sessionId }), refresh_token: 'refresh', expires_at: 1, user_id: userId }; },
    isServiceCaller: authorization => authorization === 'Bearer service-key',
  };
  return { calls, dependencies, sqlError };
}
const post = (payload, extraHeaders = {}) => new Request('https://example.test/mobile-enrollment', {
  method: 'POST', headers: { 'content-type': 'application/json', ...extraHeaders }, body: JSON.stringify(payload) });
const call = async (payload, deps, extraHeaders) => {
  const response = await handleMobileEnrollment(post(payload, extraHeaders), deps);
  return { status: response.status, body: await response.json(), headers: response.headers };
};
const names = calls => calls.map(c => c[0]);

test('the shared login returns a random ticket, sends only its hash and shows the purpose notice', async () => {
  const { calls, dependencies } = fixture();
  const ok = await call({ operation: 'verify', app: 'employee', username: 'enroll-hr', password: 'Correct-horse-1' }, dependencies);
  assert.equal(ok.status, 200);
  assert.match(ok.body.ticket, /^[A-Za-z0-9_-]{43}$/);
  assert.equal(calls[0][1].p_ticket_hash, sha(ok.body.ticket));
  assert.equal(ok.body.purpose_notice, purposeNotice);
  assert.match(purposeNotice, /No\. 9 of 2022/);
  assert.equal(ok.headers.get('cache-control'), 'no-store');
});

test('a wrong password, a lock and unexpected fields are refused', async () => {
  const wrong = fixture({ mobile_enrollment_verify_login: () => ({ result: 'invalid' }) });
  assert.deepEqual(await call({ operation: 'verify', app: 'employee', username: 'x', password: 'y' }, wrong.dependencies)
    .then(r => [r.status, r.body.code]), [401, 'INVALID_CREDENTIALS']);
  const locked = fixture({ mobile_enrollment_verify_login: () => ({ result: 'locked', locked_until: 'later' }) });
  const response = await call({ operation: 'verify', app: 'employee', username: 'x', password: 'y' }, locked.dependencies);
  assert.deepEqual([response.status, response.body.code, response.body.locked_until], [429, 'ENROLLMENT_LOCKED', 'later']);
  const extra = fixture();
  assert.equal((await call({ operation: 'verify', app: 'employee', username: 'x', password: 'y', tenant_id: tenant },
    extra.dependencies)).status, 401);
  assert.equal(extra.calls.length, 0);
});

async function submission(dev, overrides = {}) {
  const ticket = b64url(Buffer.alloc(32, 3));
  const submissionId = randomUUID();
  const photo = overrides.photo ?? jpeg;
  const signed = await dev.sign(`jentra-enrollment:submit:${submissionId}:${ticket}:${sha(overrides.signedPhoto ?? photo)}`);
  return { operation: 'submit', app: 'employee', ticket, client_submission_id: submissionId, branch_id: branch,
    display_name: 'Asha', mobile_number: '+94 77 123 4567', device_public_key: dev.key,
    device_info: { model: 'Pixel 8', os: 'android' }, photo: b64(photo),
    signature: b64(overrides.der ? der(signed) : signed) };
}

test('a signed submission uploads the photo under the device fingerprint and returns a request secret', async () => {
  const dev = await device();
  for (const useDer of [false, true]) {
    const { calls, dependencies } = fixture();
    const payload = await submission(dev, { der: useDer });
    const response = await call(payload, dependencies);
    assert.equal(response.status, 200, JSON.stringify(response.body));
    const path = `employee/${dev.fingerprint}/${payload.client_submission_id}.jpg`;
    assert.deepEqual(names(calls), ['mobile_enrollment_check_ticket', 'upload', 'mobile_enrollment_submit']);
    assert.equal(calls[0][1].p_ticket_hash, sha(payload.ticket));
    assert.deepEqual(calls[1], ['upload', path, jpeg.length]);
    assert.equal(calls[2][1].p_photo_path, path);
    assert.equal(calls[2][1].p_secret_hash, sha(response.body.request_secret));
    assert.equal(response.body.request_id, requestId);
    assert.ok(!JSON.stringify(calls).includes(response.body.request_secret), 'the secret itself never reaches the database');
  }
});

test('a forged signature, a non-JPEG photo or a bad ticket uploads nothing', async () => {
  const dev = await device(), other = await device();
  const forged = fixture();
  const payload = await submission(dev, { signedPhoto: Buffer.from('another photo') });
  assert.deepEqual(await call(payload, forged.dependencies).then(r => [r.status, r.body.code]), [401, 'ENROLLMENT_SIGNATURE_INVALID']);
  const wrongKey = fixture();
  assert.equal((await call({ ...(await submission(other)), device_public_key: dev.key }, wrongKey.dependencies)).status, 401);
  const png = fixture();
  assert.deepEqual(await call(await submission(dev, { photo: Buffer.from([0x89, 0x50, 0x4e, 0x47, 1, 2, 3]) }), png.dependencies)
    .then(r => [r.status, r.body.code]), [400, 'ENROLLMENT_PHOTO_INVALID']);
  const expired = fixture({ mobile_enrollment_check_ticket: (args, sqlError) => { throw sqlError('42501', 'ENROLLMENT_TICKET_INVALID'); } });
  assert.deepEqual(await call(await submission(dev), expired.dependencies).then(r => [r.status, r.body.code]), [403, 'ENROLLMENT_TICKET_INVALID']);
  for (const f of [forged, wrongKey, png, expired]) assert.ok(!names(f.calls).includes('upload'));
});

test('status and challenges need the request secret', async () => {
  const wrong = fixture({ mobile_enrollment_status: (args, sqlError) => { throw sqlError('42501', 'ENROLLMENT_REQUEST_NOT_FOUND'); } });
  const secret = b64url(Buffer.alloc(32, 9));
  assert.equal((await call({ operation: 'status', request_id: requestId, request_secret: secret }, wrong.dependencies)).status, 404);
  assert.equal(wrong.calls[0][1].p_secret_hash, sha(secret));
  assert.equal((await call({ operation: 'challenge', request_id: requestId, request_secret: secret }, wrong.dependencies)).status, 404);
  assert.ok(!names(wrong.calls).includes('mobile_enrollment_begin_sign_in'));
  const right = fixture();
  const challenge = await call({ operation: 'challenge', request_id: requestId, request_secret: secret }, right.dependencies);
  assert.deepEqual([challenge.status, challenge.body.challenge_id], [200, challengeId]);
});

test('the first signed sign-in creates a passwordless identity and returns a bounded session', async () => {
  const dev = await device();
  fixture.key = dev.key;
  const { calls, dependencies } = fixture();
  const signature = b64(der(await dev.sign(`jentra-enrollment:sign-in:${challengeId}:${'ab'.repeat(32)}`)));
  const response = await call({ operation: 'sign_in', challenge_id: challengeId, signature }, dependencies);
  assert.equal(response.status, 200, JSON.stringify(response.body));
  assert.deepEqual(names(calls), ['mobile_enrollment_challenge', 'mobile_enrollment_complete_sign_in', 'createUser',
    'mobile_enrollment_bind_identity', 'issueSession', 'mobile_enrollment_bound_session']);
  const created = calls[2][1];
  assert.equal(created.password, undefined);
  assert.deepEqual(created.app_metadata, { mobile_enrollment_request_id: requestId, provisioned_tenant_id: tenant });
  assert.deepEqual(calls[5][1], { p_request_id: requestId, p_user_id: userId, p_session_id: sessionId });
  assert.deepEqual([response.body.refresh_token, response.body.not_after], ['refresh', 'twelve-hours']);
});

test('a bad sign-in signature discards the challenge and consumes nothing', async () => {
  const dev = await device(), thief = await device();
  fixture.key = dev.key;
  const { calls, dependencies } = fixture();
  const signature = b64(await thief.sign(`jentra-enrollment:sign-in:${challengeId}:${'ab'.repeat(32)}`));
  assert.deepEqual(await call({ operation: 'sign_in', challenge_id: challengeId, signature }, dependencies)
    .then(r => [r.status, r.body.code]), [401, 'ENROLLMENT_SIGNATURE_INVALID']);
  assert.deepEqual(names(calls), ['mobile_enrollment_challenge', 'mobile_enrollment_discard_challenge']);
});

test('a lost race or a refused binding deletes the identity it created', async () => {
  const dev = await device();
  fixture.key = dev.key;
  const signature = async () => b64(await dev.sign(`jentra-enrollment:sign-in:${challengeId}:${'ab'.repeat(32)}`));
  const winner = '60000000-0000-0000-0000-000000000099';
  const race = fixture({ mobile_enrollment_bind_identity: () => ({ user_id: winner, created: false }) });
  race.dependencies.issueSession = async () => ({ access_token: jwt({ session_id: sessionId }), refresh_token: 'r', user_id: winner });
  assert.equal((await call({ operation: 'sign_in', challenge_id: challengeId, signature: await signature() }, race.dependencies)).status, 200);
  assert.ok(race.calls.some(c => c[0] === 'deleteUser' && c[1] === userId));
  const seats = fixture({ mobile_enrollment_bind_identity: (args, sqlError) => { throw sqlError('42501', 'ENROLLMENT_SEAT_LIMIT'); } });
  assert.deepEqual(await call({ operation: 'sign_in', challenge_id: challengeId, signature: await signature() }, seats.dependencies)
    .then(r => [r.status, r.body.code]), [403, 'ENROLLMENT_SEAT_LIMIT']);
  assert.ok(seats.calls.some(c => c[0] === 'deleteUser' && c[1] === userId));
  assert.ok(!names(seats.calls).includes('issueSession'));
});

test('reviewers get a 60-second signed photo URL through their own JWT', async () => {
  const { calls, dependencies } = fixture();
  assert.equal((await call({ operation: 'photo_url', request_id: requestId }, dependencies)).status, 401);
  const response = await call({ operation: 'photo_url', request_id: requestId }, dependencies, { authorization: 'Bearer reviewer' });
  assert.deepEqual([response.status, response.body.expires_in], [200, 60]);
  assert.deepEqual(calls[0], ['caller', 'Bearer reviewer', 'mobile_enrollment_photo', { p_request_id: requestId }]);
  assert.deepEqual(calls[1], ['signed', 'employee/a/b.jpg', 60]);
  const outsider = fixture();
  outsider.dependencies.callerRpc = async () => { throw Object.assign(new Error('ENROLLMENT_SCOPE_DENIED'), { code: '42501' }); };
  assert.equal((await call({ operation: 'photo_url', request_id: requestId }, outsider.dependencies, { authorization: 'Bearer x' })).status, 403);
});

test('only the service key purges photos, deleting objects before marking them', async () => {
  const anon = fixture();
  assert.equal((await call({ operation: 'purge' }, anon.dependencies, { authorization: 'Bearer anon' })).status, 401);
  assert.equal(anon.calls.length, 0);
  const { calls, dependencies } = fixture();
  const response = await call({ operation: 'purge' }, dependencies, { authorization: 'Bearer service-key' });
  assert.deepEqual([response.status, response.body.deleted], [200, 1]);
  assert.deepEqual(names(calls), ['mobile_enrollment_purge_claim', 'remove', 'mobile_enrollment_purge_complete']);
});

test('oversized bodies, other methods and unknown operations are refused', async () => {
  const { calls, dependencies } = fixture();
  const big = new Request('https://example.test/mobile-enrollment', { method: 'POST', body: 'x'.repeat(3 * 1024 * 1024 + 1) });
  assert.equal((await handleMobileEnrollment(big, dependencies)).status, 413);
  assert.equal((await handleMobileEnrollment(new Request('https://example.test/', { method: 'GET' }), dependencies)).status, 405);
  assert.equal((await call({ operation: 'approve' }, dependencies)).status, 400);
  assert.equal(calls.length, 0);
});
