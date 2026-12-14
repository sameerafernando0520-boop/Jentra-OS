# Jentra Employee

Android/iPhone companion for Jentra OS. Current source is **0.5.0+9** and includes employee account access, exact account-link onboarding, attendance and leave requests, own payslips, published documents, HR cases, reviews and an employee inbox. The complete product blueprint remains in [EMPLOYEE_APP_BLUEPRINT.md](../../docs/blueprint/mobile-apps/EMPLOYEE_APP_BLUEPRINT.md).

**Backend installed; device rollout pending.** The employee push, self-service,
cases and HR event candidates were installed on the development project
`xpdoufauvrbdmxgngetv` on 18 November 2026 ([install record](../../docs/verification/dev-install-20261118/installation-record.json));
the 30 October check had found them absent ([rollout record](../../docs/verification/company-employee-20261030/README.md)).
The client fails closed when those APIs are unavailable. An authenticated
walkthrough against the installed backend and physical-device delivery are not yet proven.

The app reuses Jentra's supplied artwork, bundled fonts and semantic colors. Version 0.3.2 keeps long notices scrollable on short screens so enlarged text cannot squeeze the navigation away, prevents successful sign-in from duplicating its workspace request, and distinguishes an unavailable service from a successful read with no workplaces. Version 0.3.1 introduced optimized Android packaging and removed unused photo codecs from the reachable app code. The personal navy identity header, grouped service rows, selected navigation capsules and Profile page introduced in 0.3.0 remain. At enlarged text or in Sinhala/Tamil, the dock becomes Home/Activity/More; Leave, Work and Pay remain reachable through the service screens.

## UI and feature upgrade

Version 0.3.0 adds real native profile photo selection while retaining the outlined HR help question-bubble icon introduced in 0.2.1.

- Sign-in uses “Your work. Your space.” with filled email/password controls and account-access help.
- Tap the identity header or More → My profile to choose, replace or remove your photo. Android uses the system photo selector (document selector on older supported devices); iPhone uses PHPicker on iOS 14+. No camera or library-wide access is requested. JPG/PNG photos are bounded to 8 MB and 20 megapixels; iPhone also converts system-supported still-image formats before returning a thumbnail.
- Photos are center-cropped to 256×256 JPEGs, stripped of source metadata and stored in the existing protected native store under the exact tenant/entity/branch/account/employee identity. They appear on Home and Profile, stay on this device, and are removed on sign-out. No cloud upload endpoint is installed.
- Gallery selection preserves only a bounded owner intent while the private navigator and displayed image are masked. On return the app verifies accepted employee access online before saving, then reopens Profile. Manual lock, sign-out, account/scope change or revoked access cancels the candidate. Photo bytes are evicted from the owned Flutter image provider on replacement or route disposal.
- Activity groups protected local leave drafts, uncertain command receipts and the employee's loaded shared reviews. It is not official HR request history.
- Search shared reviews by objective, comment or displayed period; filter All/To read/Received/Closed. Search is local to loaded published reviews and never sends an acknowledgement.
- Select a leave date range and see its inclusive calendar-day duration. The summary does not calculate policy-charged days, available balance or payroll impact.
- Guided HR help provides next steps for account access, leave, pay, reviews and documents. It does not create a support case or send a message.
- Light/dark appearance, English/Sinhala/Tamil and 200% text remain supported. New language copy requires the same owner language review as the first build.

## Current employee services

- Read own attendance and submit attendance evidence for staff resolution.
- Read leave policies, balances and requests; submit leave or request cancellation
  through the authoritative backend. A protected local draft is separate from a
  confirmed submission and does not change balances.
- Read own issued payslips and correction records with the required MFA. A
  synthetic payroll result is not evidence of salary payment.
- Open and follow HR cases, and read explicitly published employee documents.
  Document export rechecks current access before writing the selected local copy.
- Read the recipient-scoped inbox. Android push opt-in is available in the client,
  but requires the separately installed backend, sender identity, secrets,
  deployed worker and scheduler before actual FCM delivery can be verified.

The foundation flows remain:

- Sign in with an existing company Jentra account.
- Select an active company/entity/branch, resolve the accepted employee link, or review an exact HR-proposed link before accepting/rejecting it.
- Read employee-visible shared reviews and acknowledge receipt. Receipt does not mean agreement.
- Prepare, validate, edit and delete a local leave draft. Protected device storage, an employee/scope ownership check and a maximum 24-hour lease apply. Saving never submits leave or changes a balance.
- Change interface language (English/Sinhala/Tamil) and light/dark/device appearance.
- Hide private routes in the background; revalidate access on return. Sign out or lock the app.
- Persist a sealed command before sending; check its own receipt after an uncertain outcome and retry only the original request.

The employee gateways use the candidate `api.employee_self_*`, case, document
and inbox projections. They derive the employee from the accepted account link;
the client does not select another employee or acquire staff-wide payroll or
document permissions. Missing installed contracts are reported as unavailable.

Reviews use the dedicated `api.employee_self_reviews` projection and remain
limited to the resolved employee and employee-visible publication states.

## Configure and run

Use the workspace SDK (Flutter 3.47.5/Dart 3.13.4 in this build). From this directory:

```powershell
flutter pub get
flutter run --dart-define-from-file=.env.employee-development.json
```

Only the API URL and **public publishable key** belong in the client configuration. Copy `configuration.example.json` to the ignored `.env.employee-development.json` and fill the public connection fields. No service-role key or server secret is accepted. HTTPS is required.

```powershell
flutter test --no-pub --concurrency=1
flutter analyze --no-pub
# From the repository root, create small installable development APKs:
./scripts/employee/build_small_apks.ps1
```

## Phone enrollment candidate (Phase 4)

Behind `JENTRA_MOBILE_ENROLLMENT_CANDIDATE=true` (default false) and on Android
only, the password sign-in is replaced by phone enrollment against the
uninstalled `mobile-enrollment` candidate (`supabase/functions/mobile-enrollment/`,
`supabase/candidates/20261211090000_mobile_enrollment.sql`). With the flag off,
or in the browser, sign-in is unchanged.

1. The employee enters the HR department login the HR manager gave them. It only
   opens the enrollment form; failures and the 15-minute lockout are shown.
2. They submit a display name, a photo and their branch, with an optional
   employee or mobile number, under the PDPA (No. 9 of 2022) purpose notice.
3. Before the first submission the app creates a non-exportable P-256 key in the
   Android Keystore (`MobileEnrollmentChannel.kt`) and signs the submission with
   it. The photo is re-encoded on the phone (no EXIF, at most 2 MiB).
4. The app reads only its own request (pending, returned, rejected, approved)
   with the request secret kept in secure storage. A returned request is
   corrected and sent again on the same request; an interrupted upload is
   resent with the same submission id, so no duplicate is created.
5. Once approved, the phone signs a server challenge and receives a short
   session, which is placed on the existing Supabase client; the app then uses
   its existing APIs. When the session ends, the request is checked again: a
   revoked phone is signed out, its key deleted, and it returns to enrollment.

The shared code is in `packages/jentra_platform/lib/mobile_enrollment.dart`.
Screens are English only for now. Employee self-service changes still need an
aal2 session (see the plan's Phase 3 notes). The device pilot cases need real
Android phones; tests use fakes and never call a hosted project.

```powershell
flutter run --dart-define-from-file=.env.employee-development.json --dart-define=JENTRA_MOBILE_ENROLLMENT_CANDIDATE=true
```

## Small Android APKs

Use the optimized ARM64 APK for an ARM64 phone, or the ARMv7 APK for a 32-bit ARM phone. Each APK is a standalone installation containing one processor architecture. The build script uses release compilation, R8 code/resource shrinking, icon-font tree shaking and a separate directory for compiler debug symbols. English, Sinhala, Tamil, the supplied artwork and profile-photo support are retained. `-IncludeEmulator` also builds an x86_64 APK.

Development outputs use `build/deliverables/<version>-optimized-development/`,
with exact sizes and SHA-256 values in `apk-manifest.json`. The script rejects
debug runtime content, multiple architectures in one APK and files above a
40 MiB budget. See the [historical size reduction verification](../../docs/verification/employee-app/apk-size-20261013/result.md).

These optimized development builds use `com.jentra.employee.dev` and the existing local Android debug signer, preserving the development app's identity while disabling the debug runtime. Store releases still require a separate distribution signer. The script passes `--android-project-arg=jentraDevelopmentRelease=true` explicitly to this build and verifies the actual package identity and signature before copying an APK to deliverables. If the previous 0.3.0 APK exists, its signing certificate must also match.

The old universal debug APK is intended for developer debugging and remains a historical artifact. Its three engine architectures, unoptimized Dart kernel and validation libraries made it 169.53 MiB. [Flutter's Android build guidance](https://docs.flutter.dev/deployment/android#build-an-apk) describes per-architecture release APKs; [Flutter's app size guide](https://docs.flutter.dev/perf/app-size) explains debug overhead.

Native authenticated operation uses protected device storage. The browser uses
encrypted IndexedDB with a nonextractable Web Crypto key and an exclusive Web
Lock for the selected origin/project; unsupported browser capabilities fail
closed. Representative renders use fixtures under `test/`, which the production
entrypoint never imports. Hosted browser acceptance remains a separate check.

Android debug application ID: `com.jentra.employee.dev`; production signing uses
`com.jentra.employee` and the existing owner-approved release key. Run
`scripts/employee/build_production_release.ps1 -Environment production -ProjectRef <ref> -ConfigurationFile <file>`
from the repository root to build and verify the AAB and ARM64 APK (see
[runbook section 9](../../docs/release/first-release-runbook.md#9-app-builds-for-the-production-project)). Its final release manifest binds artifacts to
source/configuration/tool hashes and retains separate store/device acceptance
flags. See the [signing guide](../../docs/development/employee-release-signing.md).
The helper's smaller Gradle memory budget does not change app behavior.

iOS Debug/Profile use `com.jentra.employee.dev`. Android uses a secure window,
disables backup and cleartext traffic. iOS source includes a native app-switcher
cover; compiling/signing and validating it require macOS/Xcode. Store publication
and physical-device acceptance remain separate work.

HR must link an existing active account to the correct employee and provide the needed existing permissions. This app never creates an employee, grants a role or infers a match from an email address. The legacy pending-link API requires `people.view`; missing access is reported to HR rather than silently broadening the role.

## Verification boundaries

Automated tests and rendered previews verify this source. They do not prove an authenticated employee walkthrough or gallery operation on a physical Android/iPhone, installed payroll behavior, background protection on every OS, push delivery or payroll-owner acceptance. See the [profile and design update evidence](../../docs/verification/employee-app/profile-ui-20261009/result.md), [current standalone UI preview](../../docs/verification/employee-app/profile-ui-20261009/employee-app-preview.html), and [design rules](../../docs/verification/employee-app/profile-ui-20261009/design-system.md). The [icon update evidence](../../docs/verification/employee-app/hr-help-icon-20261009/result.md) remains a version 0.2.1 record, the [UI upgrade evidence](../../docs/verification/employee-app/ui-ux-20261009/result.md) remains a version 0.2.0 record, and the [first-build evidence](../../docs/verification/employee-app/progress-20261009.md) remains a version 0.1.0 record.
