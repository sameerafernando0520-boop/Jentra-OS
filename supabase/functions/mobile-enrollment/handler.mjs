// Mobile enrollment (candidate 20261211090000_mobile_enrollment.sql).
// Phones have no account: they prove the shared enrollment login, then sign
// every later step with a P-256 key that never leaves the device. The service
// RPCs see only hashes of the ticket and the request secret.
const headers = {
  'content-type': 'application/json',
  'cache-control': 'no-store',
  'access-control-allow-origin': '*',
  'access-control-allow-headers': 'authorization, apikey, content-type, x-client-info',
  'access-control-allow-methods': 'POST, OPTIONS',
};
const MAX_BODY = 3 * 1024 * 1024; // a 2 MiB JPEG in base64 plus the form fields
const MAX_PHOTO = 2 * 1024 * 1024; // matches the private bucket's file size limit
const SIGNED_URL_SECONDS = 60;
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const token = /^[A-Za-z0-9_-]{43}$/; // 32 random bytes, base64url
const base64 = /^[A-Za-z0-9+/]+={0,2}$/;
const apps = ['employee', 'sales'];

// Sri Lanka PDPA No. 9 of 2022: shown before the phone submits anything.
export const purposeNotice = 'Your organization collects the name you enter, a photo of you, the employee or ' +
  'mobile number you choose to give and basic details of this phone, only to confirm who you are and to let this ' +
  'phone use the app. Reviewers at your organization see them; the photo is kept private and shown to them for ' +
  '60 seconds at a time. Photos of returned or rejected requests are deleted after 30 days. ' +
  'Personal Data Protection Act No. 9 of 2022.';

const reply = (status, body) => new Response(JSON.stringify(body), { status, headers });
const failure = (status, code) => reply(status, { code });

// Postgres errors raised by the candidate carry an ENROLLMENT_* message; any
// other message stays on the server.
const sqlStatus = { '42501': 403, '22023': 400, '55000': 409, '40001': 409, '54000': 429, P0002: 404 };
export function fromError(error, fallback = 'ENROLLMENT_UNAVAILABLE') {
  const message = typeof error?.message === 'string' ? error.message : '';
  const code = /^ENROLLMENT_[A-Z_]+$/.test(message) ? message : fallback;
  return failure(sqlStatus[error?.code] ?? 503, code);
}

const encoder = new TextEncoder();
const hex = bytes => Array.from(bytes, b => b.toString(16).padStart(2, '0')).join('');
export const sha256 = async data =>
  hex(new Uint8Array(await crypto.subtle.digest('SHA-256', typeof data === 'string' ? encoder.encode(data) : data)));
function toBase64(bytes) {
  let text = '';
  for (let i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(text);
}
const randomToken = () => toBase64(crypto.getRandomValues(new Uint8Array(32)))
  .replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '');
function fromBase64(text, max) {
  if (typeof text !== 'string' || text.length === 0 || text.length > Math.ceil(max / 3) * 4 + 4 ||
    text.length % 4 !== 0 || !base64.test(text)) return null;
  try { return Uint8Array.from(atob(text), c => c.charCodeAt(0)); } catch { return null; }
}

// Android Keystore and iOS return DER signatures; WebCrypto wants r || s.
function p1363(signature) {
  if (signature.length === 64) return signature;
  const integer = (at) => {
    if (signature[at] !== 0x02) return null;
    const length = signature[at + 1];
    let value = signature.subarray(at + 2, at + 2 + length);
    while (value.length > 32 && value[0] === 0) value = value.subarray(1);
    if (value.length > 32 || length < 1) return null;
    const padded = new Uint8Array(32);
    padded.set(value, 32 - value.length);
    return { padded, next: at + 2 + length };
  };
  if (signature[0] !== 0x30 || signature[1] !== signature.length - 2) return null;
  const r = integer(2);
  const s = r && integer(r.next);
  if (!s || s.next !== signature.length) return null;
  const out = new Uint8Array(64);
  out.set(r.padded);
  out.set(s.padded, 32);
  return out;
}
export async function verifySignature(publicKey, signature, message) {
  const key = fromBase64(publicKey, 400);
  const raw = fromBase64(signature, 80);
  const sig = raw && p1363(raw);
  if (!key || !sig) return false;
  try {
    const imported = await crypto.subtle.importKey('spki', key, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']);
    return await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, imported, sig, encoder.encode(message));
  } catch {
    return false;
  }
}
const sessionId = accessToken => {
  try {
    const part = accessToken.split('.')[1].replaceAll('-', '+').replaceAll('_', '/');
    const claims = JSON.parse(atob(part + '='.repeat((4 - part.length % 4) % 4)));
    return typeof claims.session_id === 'string' && uuid.test(claims.session_id) ? claims.session_id : null;
  } catch {
    return null;
  }
};

async function readJson(request) {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const bytes = new Uint8Array(MAX_BODY);
  let length = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      if (value.byteLength > bytes.length - length) {
        void reader.cancel().catch(() => {});
        return 'too_large';
      }
      bytes.set(value, length);
      length += value.byteLength;
    }
    const payload = JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(bytes.subarray(0, length)));
    return payload && typeof payload === 'object' && !Array.isArray(payload) ? payload : null;
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
}
const only = (payload, keys) => Object.keys(payload).every(key => keys.includes(key));
const id = value => (typeof value === 'string' && uuid.test(value.toLowerCase()) ? value.toLowerCase() : null);

async function verify(payload, deps) {
  const { app, username, password } = payload;
  if (!apps.includes(app) || typeof username !== 'string' || username.length < 1 || username.length > 64 ||
    typeof password !== 'string' || password.length < 1 || password.length > 72 ||
    !only(payload, ['operation', 'app', 'username', 'password'])) return failure(401, 'INVALID_CREDENTIALS');
  const ticket = randomToken();
  const result = await deps.rpc('mobile_enrollment_verify_login', {
    p_app: app, p_username: username, p_password: password, p_ticket_hash: await sha256(ticket) });
  if (result?.result === 'locked') return reply(429, { code: 'ENROLLMENT_LOCKED', locked_until: result.locked_until });
  if (result?.result === 'unavailable') return failure(403, 'ENROLLMENT_UNAVAILABLE');
  if (result?.result !== 'ok') return failure(401, 'INVALID_CREDENTIALS');
  return reply(200, { ticket, app, organization: result.organization, expires_at: result.expires_at,
    branches: result.branches, purpose_notice: purposeNotice });
}

async function submit(payload, deps) {
  const fields = ['operation', 'app', 'ticket', 'client_submission_id', 'branch_id', 'display_name',
    'employee_number', 'mobile_number', 'device_public_key', 'device_info', 'photo', 'signature'];
  const submission = id(payload.client_submission_id);
  const branch = id(payload.branch_id);
  if (!apps.includes(payload.app) || !token.test(payload.ticket ?? '') || !submission || !branch ||
    !only(payload, fields)) return failure(400, 'ENROLLMENT_REQUEST_INVALID');
  const ticketHash = await sha256(payload.ticket);
  try {
    await deps.rpc('mobile_enrollment_check_ticket', { p_ticket_hash: ticketHash, p_app: payload.app });
  } catch (error) {
    return fromError(error, 'ENROLLMENT_TICKET_INVALID');
  }
  const photo = fromBase64(payload.photo, MAX_PHOTO);
  if (!photo || photo.length > MAX_PHOTO || photo[0] !== 0xff || photo[1] !== 0xd8 || photo[2] !== 0xff) {
    return failure(400, 'ENROLLMENT_PHOTO_INVALID');
  }
  const key = fromBase64(payload.device_public_key, 400);
  // Proves the submitter holds the private key it registers, for this ticket and this photo.
  const message = `jentra-enrollment:submit:${submission}:${payload.ticket}:${await sha256(photo)}`;
  if (!key || !(await verifySignature(payload.device_public_key, payload.signature, message))) {
    return failure(401, 'ENROLLMENT_SIGNATURE_INVALID');
  }
  const path = `${payload.app}/${await sha256(key)}/${submission}.jpg`;
  try {
    await deps.upload(path, photo);
  } catch {
    return failure(503, 'ENROLLMENT_UPLOAD_FAILED');
  }
  const secret = randomToken();
  try {
    const result = await deps.rpc('mobile_enrollment_submit', {
      p_ticket_hash: ticketHash, p_app: payload.app, p_client_submission_id: submission, p_branch_id: branch,
      p_display_name: payload.display_name ?? null, p_photo_path: path,
      p_employee_number: payload.employee_number ?? null, p_mobile_number: payload.mobile_number ?? null,
      p_device_public_key: payload.device_public_key, p_device_info: payload.device_info ?? {},
      p_secret_hash: await sha256(secret) });
    return reply(200, { request_id: result.request_id, request_secret: secret, status: result.status,
      replay: result.replay, submissions: result.submissions });
  } catch (error) {
    return fromError(error);
  }
}

async function status(payload, deps) {
  const request = id(payload.request_id);
  if (!request || !token.test(payload.request_secret ?? '') ||
    !only(payload, ['operation', 'request_id', 'request_secret'])) return failure(404, 'ENROLLMENT_REQUEST_NOT_FOUND');
  try {
    return reply(200, await deps.rpc('mobile_enrollment_status',
      { p_request_id: request, p_secret_hash: await sha256(payload.request_secret) }));
  } catch (error) {
    return error?.code === '42501' ? failure(404, 'ENROLLMENT_REQUEST_NOT_FOUND') : fromError(error);
  }
}

async function challenge(payload, deps) {
  const found = await status(payload, deps); // the request secret gates challenge creation
  if (found.status !== 200) return found;
  try {
    const result = await deps.rpc('mobile_enrollment_begin_sign_in', { p_request_id: id(payload.request_id) });
    return reply(200, { challenge_id: result.challenge_id, nonce: result.nonce, expires_at: result.expires_at });
  } catch (error) {
    return fromError(error);
  }
}

async function signIn(payload, deps) {
  const challengeId = id(payload.challenge_id);
  if (!challengeId || typeof payload.signature !== 'string' ||
    !only(payload, ['operation', 'challenge_id', 'signature'])) return failure(401, 'ENROLLMENT_SIGNATURE_INVALID');
  let pending;
  try {
    pending = await deps.rpc('mobile_enrollment_challenge', { p_challenge_id: challengeId });
  } catch (error) {
    return fromError(error);
  }
  const message = `jentra-enrollment:sign-in:${challengeId}:${pending.nonce}`;
  if (!(await verifySignature(pending.public_key, payload.signature, message))) {
    await deps.rpc('mobile_enrollment_discard_challenge', { p_challenge_id: challengeId }).catch(() => {});
    return failure(401, 'ENROLLMENT_SIGNATURE_INVALID');
  }
  try {
    const done = await deps.rpc('mobile_enrollment_complete_sign_in', { p_challenge_id: challengeId });
    let userId = done.user_id;
    if (!userId) {
      // First sign-in after approval: a passwordless identity on the existing role.
      const created = await deps.createUser({ email: done.email, email_confirm: true,
        app_metadata: { mobile_enrollment_request_id: done.request_id, provisioned_tenant_id: done.tenant_id } });
      let bound;
      try {
        bound = await deps.rpc('mobile_enrollment_bind_identity', { p_request_id: done.request_id, p_user_id: created.id });
      } catch (error) {
        await deps.deleteUser(created.id).catch(() => {});
        throw error;
      }
      if (bound.user_id !== created.id) await deps.deleteUser(created.id).catch(() => {}); // lost the race
      userId = bound.user_id;
    }
    const session = await deps.issueSession(done.email);
    const sid = session?.access_token && sessionId(session.access_token);
    if (!sid || session.user_id !== userId) return failure(503, 'ENROLLMENT_UNAVAILABLE');
    const bounded = await deps.rpc('mobile_enrollment_bound_session',
      { p_request_id: done.request_id, p_user_id: userId, p_session_id: sid });
    return reply(200, { access_token: session.access_token, refresh_token: session.refresh_token,
      expires_at: session.expires_at, not_after: bounded.not_after, tenant_id: done.tenant_id, app: done.app });
  } catch (error) {
    return fromError(error);
  }
}

async function photoUrl(payload, request, deps) {
  const requestId = id(payload.request_id);
  if (!requestId || !only(payload, ['operation', 'request_id'])) return failure(400, 'ENROLLMENT_REQUEST_INVALID');
  const authorization = request.headers.get('authorization') ?? '';
  if (!/^Bearer \S+$/.test(authorization)) return failure(401, 'ENROLLMENT_SESSION_REQUIRED');
  try {
    // The reviewer's own JWT: the RPC checks the review permission at the request's branch.
    const path = await deps.callerRpc(authorization, 'mobile_enrollment_photo', { p_request_id: requestId });
    return reply(200, { url: await deps.signedUrl(path, SIGNED_URL_SECONDS), expires_in: SIGNED_URL_SECONDS });
  } catch (error) {
    return fromError(error, 'ENROLLMENT_FORBIDDEN');
  }
}

async function purge(request, deps) {
  if (!deps.isServiceCaller(request.headers.get('authorization') ?? '')) return failure(401, 'ENROLLMENT_FORBIDDEN');
  try {
    const paths = await deps.rpc('mobile_enrollment_purge_claim', { p_limit: 50 });
    if (!Array.isArray(paths) || paths.length === 0) return reply(200, { deleted: 0 });
    await deps.remove(paths);
    return reply(200, { deleted: await deps.rpc('mobile_enrollment_purge_complete', { p_paths: paths }) });
  } catch (error) {
    return fromError(error);
  }
}

export async function handleMobileEnrollment(request, deps) {
  if (request.method === 'OPTIONS') return new Response(null, { status: 204, headers });
  if (request.method !== 'POST') return failure(405, 'METHOD_NOT_ALLOWED');
  const payload = await readJson(request);
  if (payload === 'too_large') return failure(413, 'REQUEST_TOO_LARGE');
  if (!payload) return failure(400, 'INVALID_REQUEST');
  try {
    switch (payload.operation) {
      case 'verify': return await verify(payload, deps);
      case 'submit': return await submit(payload, deps);
      case 'status': return await status(payload, deps);
      case 'challenge': return await challenge(payload, deps);
      case 'sign_in': return await signIn(payload, deps);
      case 'photo_url': return await photoUrl(payload, request, deps);
      case 'purge': return await purge(request, deps);
      default: return failure(400, 'INVALID_REQUEST');
    }
  } catch (error) {
    return fromError(error);
  }
}
