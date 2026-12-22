# Mobile enrollment pilot cases and evidence

Set-up and people: [pilot-plan.md](pilot-plan.md). Fill every **Evidence** block. Result is one of
Pass, Pass with note, Fail. Times are Asia/Colombo.

## Evidence queries (read-only, SQL editor, as the owner)

Replace `<org>` with the organization id and `<request>` with the request id.

```sql
-- Q-req: requests of an organization
select id, app, display_name, status, submissions, branch_id, approved_branch_id,
       employee_id is not null as linked, revoked_reason, decided_at, revoked_at,
       last_sign_in_at, photo_deleted_at
from mobile_enrollment.requests where tenant_id = '<org>' order by submitted_at;

-- Q-events: audit trail (device and time of every step)
select event_type, app, request_id, occurred_at
from mobile_enrollment.events where tenant_id = '<org>' order by occurred_at desc limit 20;

-- Q-login: shared logins (no hash shown)
select app, username, failed_attempts, locked_until, rotated_at, version
from mobile_enrollment.logins where tenant_id = '<org>';

-- Q-sessions: live sessions of an enrolled identity
select count(*) as sessions from auth.sessions
where user_id = (select user_id from mobile_enrollment.requests where id = '<request>');

-- Q-photos: photo objects left for an organization's requests
select r.status, count(o.id) as photos
from mobile_enrollment.requests r
left join storage.objects o on o.bucket_id = 'jentra-enrollment-photos' and o.name = r.photo_path
where r.tenant_id = '<org>' group by r.status;
```

## Set-up checks

| Id | Steps | Expected | Evidence | Result |
|---|---|---|---|---|
| S1 | Install the Employee and Sales APKs on every phone. Open each app. | The app shows the shared-login screen. The build's commit and SHA-256 match the release gate. | Screenshot `S1-<phone>.png`; APK SHA-256: ______ | |
| S2 | As the authorized organization administrator, set the Employee and Sales logins. Repeat for Org B with its own administrator. Confirm a branch manager alone cannot change either login. | Each login saves; Q-login shows one row per app with `failed_attempts = 0`. | Q-login output: ______ | |
| S3 | From a phone, try to open `https://<ref>.supabase.co/storage/v1/object/public/jentra-enrollment-photos/x.jpg`. | Refused: the bucket is private. | Screenshot `S3.png` | |

## Baseline cases

| Id | Steps | Expected | Evidence | Result |
|---|---|---|---|---|
| C1 Two people, one Employee login | P1 and P2 each enter the Org A Employee login, read the purpose notice, submit name and photo (P1 adds the employee number). | Two pending requests in branch A1, one per phone. Neither phone shows the other's request. | Q-req; screenshots `C1-P1-pending.png`, `C1-P2-pending.png` | |
| C2 Approve and open | The A1 HR manager opens each request, views the photo, links P1 and P2 to their roster records, approves. Each phone signs in. | Status `approved`, `linked = true`, `last_sign_in_at` set. Each person sees only their own profile and HR services. The photo URL stops working after 60 seconds. | Q-req; Q-events (`approve`, `sign_in`); `C2-P1-home.png` | |
| C3 Two reps, one Sales login | P3 and P4 enroll in the Sales app with the Org A Sales login. The A1 Sales manager approves with branch A1 and their customers. | Both open Field Sales with only their assigned customers. | Q-req; `C3-P3-customers.png`, `C3-P4-customers.png` | |
| C4 Organization isolation | P6 enrolls in Org B with the Org B login; Org B owner approves. P6 then tries the Org A login on a second install. P1 looks for Org B data. | Org B's queue shows only P6; Org A's queue never shows P6. Neither person sees the other organization's records. | Q-req for both orgs; `C4-queues.png` | |
| C5 Branch scope | P5 enrolls with the Org A Employee login, choosing branch A2. The A1 HR manager opens the queue; then the A2 HR manager. | P5's request is visible and decidable only by the A2 manager. The A1 manager cannot see or decide it, or open its photo. | `C5-A1-queue.png`, `C5-A2-queue.png`; Q-req | |

## Required pilot cases

| Id | Steps | Expected | Evidence | Result |
|---|---|---|---|---|
| C6 Wrong profile | A new person P7 (or P2 on a spare phone after C9 is reset) submits a name that does not match the roster. The A1 HR manager **returns** it with a note; the person corrects and resubmits. Then repeat and **reject**. Separately: the manager approves P1 linked to the wrong roster record, notices, and revokes with reason `other`, then P1 resubmits and is approved against the right record. | Return: the phone shows the note; resubmitting updates the **same** request (`submissions` goes up, still one row). Reject: the phone shows rejected; no identity is created. Wrong link: after revocation the phone is signed out at once; after re-approval it opens the right profile. | Q-req before and after; Q-events (`return`, `reject`, `revoke`); `C6-returned-note.png` | |
| C7 Duplicate submission | P2 taps Send twice quickly, then reopens the app and sends again while pending. | Still one request for that phone and app (`submissions` may increase); the queue shows one entry. | Q-req (one row for P2's phone); Q-events | |
| C8 Interrupted upload | On P4's phone, turn on airplane mode as Send is pressed (or kill the app during the upload). Turn the network back on and reopen the app. | The app retries by itself (twice), then offers "Send again". After a restart it still uses the same submission id: one request, one current photo. | Q-req (one row); Q-photos; `C8-send-again.png` | |
| C9 Phone change | P1 moves to the spare phone. The A1 HR manager revokes P1's old phone with reason `phone_change`. P1 enrolls on the spare phone and is approved. Then try the old phone. | Old phone signed out at once and back at the login with a notice; its sessions are 0. Only one approved phone for P1 at any time; approving a second phone before revoking the first is refused. | Q-req; Q-sessions for the old request (0); `C9-old-phone-notice.png` | |
| C10 Password change | The Org A administrator rotates the Employee login. P1 and P2 keep using their apps. A new person tries the old login, then the new one. Then enter a wrong login 5 times. Finally, the A1 HR manager changes their own account password and signs in again. | Approved phones keep working after rotation. The old login is refused, the new one works. Five wrong attempts lock the login for 15 minutes (`locked_until` set) and the app says so. The manager's own password change does not affect enrolled phones. | Q-login before and after; `C10-locked.png` | |
| C11 Branch change | P3 moves from A1 to A2. The A1 Sales manager revokes with reason `branch_change`. P3 resubmits choosing A2; the A2 manager approves. | After revocation P3 loses A1 data at once. After re-approval P3 sees only A2 data and A2 customers. The A1 manager no longer sees P3's request as decidable. | Q-req; Q-events; `C11-A2-home.png` | |
| C12 Exit | P4 leaves. The A1 Sales manager revokes with reason `exit` and the Org A administrator rotates the Sales login after the exit. | P4's phone is signed out at once, its sessions are 0, and any further API call fails. P3 keeps working after the rotation. | Q-req; Q-sessions (0); Q-login (rotated); `C12-signed-out.png` | |

## Sign-off

| | Name | Date | Signature |
|---|---|---|---|
| Pilot lead | | | |
| Recorder | | | |
