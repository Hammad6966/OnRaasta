# Registration, verification and job deadlines

## Account registration and verification

Driver and Mechanic registration requires a 2–100 character name without markup or control characters, a valid email address, a Pakistani mobile number and a password with at least eight non-padding characters and at most 72 UTF-8 bytes. The API accepts local and +92 mobile formats and stores the existing ten-digit canonical representation. Email is normalized to lowercase. Existing accounts without email retain password access. An existing phone or email returns 409, including an unverified account. A repeated signup cannot replace its password, name or role.

| Endpoint | Behavior |
| --- | --- |
| `POST /api/auth/register` | Creates the unverified user and starts a configured verification challenge, returning 201 and an opaque registration token. An unavailable delivery mode returns 503. |
| `POST /api/auth/verify-otp` | Requires the same phone, current registration token and the configured code length. Demo uses five digits. Twilio and loopback development use six. Success consumes the challenge, marks the user verified and issues the existing access/refresh session. Wrong code is 400, expired or provider-ended challenge 410, locked challenge 429. |
| `POST /api/auth/resend-otp` | Requires the current registration token and enforces a 60-second server cooldown. Issues a replacement proof and challenge. Expired or locked codes can be replaced, subject to cooldown and rate limits. |
| `POST /api/auth/resume-registration` | Verifies the pending account's original password before it can request a fresh challenge. Flutter reaches this workflow after a correct sign-in attempt for an unverified account. |
| `POST /api/auth/login` | Verified users retain phone/password sign-in and secure session storage. Existing password lockout and refresh rotation remain active. |

The server accepts a code for five minutes and locks a challenge after ten failed checks. Atomic database reservations serialize checks and prevent a replaced or consumed proof from issuing another session. The server stores a hash of the registration proof and challenge metadata, not the OTP. OTP values and provider payloads are absent from response and application log messages. The direct Verify integration confirms the provider SID and cancels the previous verification before requesting a replacement. Provider quotas can end the challenge before the app's own limit. OTP entry has separate expiry and resend countdowns derived from server time and a shake on invalid input.

### Delivery configuration

- Leave `OTP_DELIVERY_MODE` blank to disable code issuance. Password sign-in for verified accounts works independently.
- For a temporary Northflank demo, set `OTP_DELIVERY_MODE=demo` and `DEMO_OTP_ALLOWED_PHONES` to a comma-separated list of Pakistani mobile numbers controlled by the demo team. Replace all placeholders with actual test numbers. Local `03…` and international `+923…` formats normalize to the same number. An empty or invalid list disables demo verification. Registration, verification and resend reject numbers outside the list with 403. The fixed demo code is `12345` and no SMS is sent. The app needs a build that recognizes demo challenges. Keep regular accounts and personal numbers out of the allowlist. Demo-verified accounts remain verified after demo mode is disabled.
- To return the existing Northflank backend to real SMS, set `OTP_DELIVERY_MODE=twilio`, unset `DEMO_OTP_ALLOWED_PHONES` and `DEV_OTP`, and supply `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` and `TWILIO_VERIFY_SERVICE_SID` as runtime secrets. Configure the Verify service to issue six-digit codes. Apply the environment and restart the backend instance. Pending demo challenges require a replacement through resend or sign-in to resume, subject to the existing cooldown.
- For isolated development, set `NODE_ENV=development`, `OTP_DELIVERY_MODE=development`, `HOST=127.0.0.1` and a locally chosen six-digit `DEV_OTP`. Development OTP refuses a non-loopback listener. It sends no SMS and the user enters the test code out of band. Replacement invalidates the previous registration proof. The development digits themselves are fixed by configuration.
- The pre-existing Twilio Verify path is opt-in through `OTP_DELIVERY_MODE=twilio` and the existing `TWILIO_ACCOUNT_SID`, `TWILIO_AUTH_TOKEN` and `TWILIO_VERIFY_SERVICE_SID` runtime secrets. Production use depends on an existing approved account and may incur provider charges. No real SMS, provider configuration change or expenditure was used in verification. Returning OTP login and automated password reset remain outside the current zero-cost release path. [Verify check lifecycle](https://www.twilio.com/docs/verify/api/verification-check) · [Verification replacement](https://www.twilio.com/docs/verify/api/verification) · [Provider quotas](https://www.twilio.com/docs/verify/api/rate-limits-and-timeouts)

The 60-second cooldown carries forward the previous UI interval. A distinct verification IP throttle permits the application's ten checks within the challenge lifetime. Registration, resend, resume and password login keep their existing IP throttle. Validate the effective requester-IP handling during Northflank configuration, along with deployment secret scope.

Driver profile validation uses the same name and email rules. Vehicle make/model and optional colour reject markup, and plate/year bounds are checked on both sides. Mechanics retain allowlisted skills and the existing 1–100 km service radius. New mechanic profiles require validated CNIC sides, the existing mechanic certificate and applicable license/workshop evidence before approval and new work. Document evidence uploads are capped at 5 MiB each. Existing manually approved profiles with no evidence revision retain their previously supported eligibility. Replacing submitted evidence requires review before receiving new work. Current assignments keep their existing policy.

## Job lifecycle

The normal sequence is `pending` → `bidding` when an offer is submitted → `accepted` → `en_route` → `arrived` → `in_progress` → `completed`. The driver owns acceptance. One bid per mechanic per job is enforced even after withdrawal or expiry. Acceptance and expiry coordinate through the same transactional Job write, and bid and job timestamps are checked before assignment. Completed jobs stay terminal. The existing reasoned and audited Admin cancellation remains. Driver cancellation currently also permits accepted and en-route jobs before arrival. This is a retained SDS deviation requiring disposition. Driver filing during repair moves the job to `disputed`, and only the Admin decision can close it. ETB remains outstanding. [Dispute policy](dispute-resolution.md)

**Arrival** defaults to 50 m. `JOB_ARRIVAL_RADIUS_METERS` can specify an approved alternative. The en-route job must have a real, correctly scoped, sufficiently fresh GPS observation, and distance plus reported accuracy must fit the radius. Arrival records `gps_proximity`. Setting `JOB_ARRIVAL_ALLOW_MANUAL=true` explicitly permits an unavailable or unusable fix to result in an audited `manual_override` marker on the job. A valid distant fix still fails. The manual policy requires supervisor approval. GPS proximity does not establish repair activity. Location visibility follows the [existing access policy](location-privacy-and-ai-boundary.md).

**Expiry** uses server timestamps. `JOB_REQUEST_TTL_MINUTES` and `JOB_BID_TTL_MINUTES` optionally configure positive whole-minute durations for new records only. The SDS specifies a timeout but gives no numeric duration. Blank leaves the corresponding deadline unset. A bid cannot outlive its request. On deadline, an unassigned request is closed as `cancelled` with `closureReason=request_expired`. Its pending offers become `expired`. The backend's existing 30-second housekeeping tick persists due statuses and publishes scoped notifications. Reads and mutations apply deadlines immediately, independently of the sweep. Accepted and completed records do not expire.

**Decline and withdrawal** use `PATCH /api/jobs/:id/decline` for the mechanic's own eligible open request. The decision is persisted and prevents its reappearance. If that mechanic already has a pending bid, the same transaction closes it as `withdrawn` before the deadline or `expired` after the offer deadline. Once an assignment wins, the action returns a conflict. Other pending offers that lose to the winner are `declined`. The Driver gets an authenticated bid change hint and refreshed offers. The expiry notices contain no exact mechanic coordinates or private bid details.

The new columns and MongoDB indexes are additive. Coordinate the Flutter and backend release because registration verification now requires its opaque proof. Before release, agree the deadline durations, delivery mode, retained cancellation and legacy mechanic policies, then verify eligibility, transactions and provider behavior using isolated infrastructure. No cloud or physical-device verification was performed.

## Local verification

From the repository root, with the existing local ONNX environment on `PATH`:

```powershell
$env:Path = (Resolve-Path '.task-temp/ort-verify/Scripts').Path + ';' + $env:Path
$env:ONRAASTA_TEST_AI_HTTP = 'true'
$env:ONRAASTA_TEST_REAL_MODELS = '1'
node --test backend/test/registration-otp.test.js backend/test/job-deadlines.test.js backend/test/lifecycle.test.js backend/test/tracking.test.js backend/test/security.test.js backend/test/session.test.js backend/test/profile.test.js backend/test/uploads.test.js backend/test/admin.test.js backend/test/assignment.test.js backend/test/notifications.test.js backend/test/ai-proxy.test.js backend/test/presence.test.js backend/test/recommendation.test.js
```

**238 passed, zero failed or skipped.** The existing INT8 model returned `flat_tire` at `0.8471689377611075` in the authenticated loopback proxy check. OTP delivery and MongoDB transactions used fixtures. This run does not attest to Twilio quotas or real Mongo replica-set race timing. JavaScript syntax checks passed for 29 backend source files.

From `mobile/`, using the installed Flutter SDK:

```powershell
flutter test --no-pub --reporter expanded test/registration_rules_test.dart test/session_test.dart test/lifecycle_state_test.dart test/tracking_test.dart test/bidding_flow_test.dart test/bidding_navigation_test.dart test/mechanic_presence_test.dart test/documents_widget_test.dart test/ai_proxy_test.dart test/recommendation_test.dart
flutter analyze --no-pub --no-fatal-infos lib/main.dart lib/core/validation/account_validation.dart lib/models/registration_challenge.dart lib/core/widgets/file_upload_dialog.dart lib/features/auth/login_screen.dart lib/features/auth/signup_screen.dart lib/features/auth/otp_screen.dart lib/features/mechanic/new_request_detail.dart lib/features/mechanic/mechanic_home_screen.dart lib/features/mechanic/mechanic_profile_edit.dart lib/features/mechanic/document_upload_screen.dart lib/features/user/mechanics_found_screen.dart lib/features/user/user_profile_screen.dart lib/features/shared/notifications_screen.dart lib/services/bidding_service.dart lib/services/mechanic_service.dart test/registration_rules_test.dart
```

**209 Flutter tests passed.** Analysis returned exit 0 with 24 informational diagnostics and zero warnings or errors. The Windows runs invoked the Flutter tool snapshot with the bundled Dart executable. `git diff --check` passed.

## Changed files

- Created backend `src/services/registration-otp.service.js`, `src/services/job-deadlines.service.js`, `src/utils/account-validation.js`, `test/registration-otp.test.js` and `test/job-deadlines.test.js`.
- Updated backend `.env.example`, `src/index.js`, controllers `auth`, `bids`, `jobs` and `mechanics`, middleware `error`, `rate-limit` and `request-validation`, models `User`, `Mechanic`, `Job` and `Bid`, and routes `auth`, `jobs` and `mechanics`. Updated services `access`, `admin`, `assignment`, `job-lifecycle`, `job-tracking`, `media`, `notification-events`, `presence`, `recommendation` and `twilio`, plus `src/socket/socket.js` and backend tests `admin`, `lifecycle`, `security` and `uploads`.
- Created Flutter `lib/core/validation/account_validation.dart`, `lib/models/registration_challenge.dart` and `test/registration_rules_test.dart`. Updated `lib/main.dart`, auth screens `login`, `signup` and `otp`, mechanic screens `new_request_detail`, `mechanic_home`, `mechanic_profile_edit` and `document_upload`, Driver screens `mechanics_found` and `user_profile`, shared `notifications_screen` and `file_upload_dialog`, and services `bidding_service` and `mechanic_service`.
- Updated the root README and [SDS audit](SDS_REQUIREMENTS_AUDIT.md), and added this guide. The source SDS was preserved.
