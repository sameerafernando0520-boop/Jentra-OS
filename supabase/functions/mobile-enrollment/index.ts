import { createClient } from "npm:@supabase/supabase-js@2.76.1";
import { handleMobileEnrollment } from "./handler.mjs";

// Candidate only. Phones call this without a JWT (verify_jwt = false): the
// service RPCs see only hashes of their ticket and request secret. A reviewer's
// photo request runs the RPC with the reviewer's own JWT.
const bucket = "jentra-enrollment-photos";
const json = { "content-type": "application/json", "cache-control": "no-store" };

const sameText = (a: string, b: string) => {
  const left = new TextEncoder().encode(a), right = new TextEncoder().encode(b);
  let difference = left.length ^ right.length;
  for (let i = 0; i < Math.max(left.length, right.length); i++) difference |= (left[i] ?? 0) ^ (right[i] ?? 0);
  return difference === 0;
};

Deno.serve(async (request: Request) => {
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const publicKey = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url?.startsWith("https://") || !serviceKey || !publicKey) {
    return new Response(JSON.stringify({ code: "ENROLLMENT_UNAVAILABLE" }), { status: 503, headers: json });
  }
  const auth = { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false };
  const admin = createClient(url, serviceKey, { auth });
  // deno-lint-ignore no-explicit-any
  const unwrap = ({ data, error }: { data: any; error: unknown }) => {
    if (error) throw error;
    return data;
  };
  return handleMobileEnrollment(request, {
    rpc: async (name: string, args: Record<string, unknown>) => unwrap(await admin.schema("api").rpc(name, args)),
    callerRpc: async (authorization: string, name: string, args: Record<string, unknown>) => {
      const caller = createClient(url, publicKey, { auth, global: { headers: { Authorization: authorization } } });
      return unwrap(await caller.schema("api").rpc(name, args));
    },
    upload: async (path: string, bytes: Uint8Array) =>
      unwrap(await admin.storage.from(bucket).upload(path, bytes, { contentType: "image/jpeg", upsert: true })),
    remove: async (paths: string[]) => unwrap(await admin.storage.from(bucket).remove(paths)),
    signedUrl: async (path: string, seconds: number) =>
      unwrap(await admin.storage.from(bucket).createSignedUrl(path, seconds)).signedUrl,
    createUser: async (attributes: Parameters<typeof admin.auth.admin.createUser>[0]) =>
      unwrap(await admin.auth.admin.createUser(attributes)).user,
    deleteUser: async (id: string) => unwrap(await admin.auth.admin.deleteUser(id)),
    // A one-time link exchanged at once for a session; the link never leaves this function.
    issueSession: async (email: string) => {
      const link = unwrap(await admin.auth.admin.generateLink({ type: "magiclink", email }));
      const exchange = createClient(url, publicKey, { auth });
      const { session } = unwrap(await exchange.auth.verifyOtp({ type: "email", token_hash: link.properties.hashed_token }));
      return session && { access_token: session.access_token, refresh_token: session.refresh_token,
        expires_at: session.expires_at, user_id: session.user.id };
    },
    isServiceCaller: (authorization: string) => sameText(authorization, `Bearer ${serviceKey}`),
  });
});
