# SDS software close-out

[Original SDS](OnRaasta%20SDS%20Complete.docx) · [Current traceability matrix](SDS_REQUIREMENTS_AUDIT.md) · [Design diagrams](diagrams/README.md)

## Original Missing and Partial findings

The four Missing rows at the start were **M-07.e** (Admin OBD monitoring), **API.geocoding** (Google REST reverse lookup), **ARC.ci** (PR checks and deployment), and **NFR.design_docs** (diagrams and milestone screenshots). The first two remain Missing. The latter two are now Partial with a local workflow definition and reconstructed diagrams.

| Original Partial row | Disposition |
| --- | --- |
| M-01.c | Keep the existing secure OTP challenge. Live delivery and provider expiry behavior remain to verify. |
| M-02.h | Keep existing deadlines and cancellation authorization. Approve the retained pre-arrival window and configure deadline values. |
| M-03.b | Persist the Mechanic's selected booking estimate separately from arrival ETA. Implemented. |
| M-03.f | Existing arrival and job guards remain. Supervisor disposition and physical checks are pending. |
| M-07.d | Add online-mechanic/SOS counts, booked amounts and a temporal repair heatmap. Booked revenue remains a deviation. |
| M07 | Add Closest sort, confirmed-fault chip and slide-in for new offers. Implemented. |
| M08 | Show current CNIC evidence status independently of approval. Implemented. |
| M10 | Show actual completed service and agreed itemization on the rating form. Implemented. |
| M15 | Show authorized breakdown map and minimal vehicle details. Implemented. |
| M22 | Add the Admin Overview SOS banner and verified online count. Implemented. |
| M26 | Add the daily and booked trend charts and a temporal heatmap of actual repairs. Cash revenue is unavailable. |
| SEC.transport | Require HTTPS for release origins. Hosted TLS and certificate pinning still need disposition. |
| SEC.validation | Extend bid date validation and moderation reason checks. Cross-project input review remains pending. |
| SEC.logging | Redact HTTP request values and raw startup exceptions. Winston and provider-wide verification remain pending. |
| NFR.structure | Existing separation remains. No codebase-wide Riverpod migration or style rewrite was performed. |
| TC05 | Local tenth-check lock remains covered. Verify the provider permits the specified tenth check. |
| TC11 | Acceptance, alternatives and push request are covered by fixtures. Physical FCM delivery remains open. |
| TEST.ai | Model-free fixture CI exists. The frozen model still needs independent assessment against the SDS target. |

## Implementation and API decisions

- **ETB** means estimated time of booking in SDS D6. The current offer form accepts an explicitly picked local date and time, sends UTC as optional `estimatedBookingAt` through `POST /api/bids`, and rejects invalid or past inputs. Bids, assignments and the Admin job view preserve it. Legacy offers omit it. It has no effect on acceptance expiry, mechanics' travel estimates or scheduling.
- **Opportunity map** uses `GET /api/jobs/:id/opportunity?details=true` with current approved mechanic presence and service-radius authorization. Only this response adds stored vehicle make, model and optional year. It omits the owner's plate, vehicle ID and other personal data. Flutter shows no map marker without a server-confirmed point. Closest bid sorting uses the existing privacy-banded distance and places offers with unavailable distances last.
- **Verification** exposes only a CNIC outcome on existing authorized bid and assignment responses. The profile distinguishes that badge from account approval. Both uploaded CNIC sides and a recorded verified review are required for the badge.
- **Analytics** uses `GET /api/admin/activity` for 30 UTC calendar days of job counts and a seven-day-of-week by 24-hour grid of persisted assigned repair starts. No mechanic identity, GPS data or OBD record is included. The monthly chart uses existing audited booked amounts. The Dashboard listens for authorized SOS refresh hints and reads the count from `GET /api/admin/sos/active-count`. Both endpoints require Admin access.
- **Review moderation** uses `PATCH /api/admin/jobs/:id/review-flag` with `{flagged, reason}`. Admin confirmation is required. A transaction writes the moderation flag and audit record. Flagging hides the prose in public mechanic reviews. It leaves the rating and count intact and allows an audited restoration. The existing completed-job review and job-file authorization policies still apply.
- **Photo review** confirmed that three uniquely indexed slots, the 384 KiB compressed cap, 14-day expiry checks and MongoDB TTL remain in force. Storage usage and TTL removal still need isolated Atlas verification. Receipt access and the 15% booked commission are unchanged.
- **Recovery and OBD**. The existing development OTP does not deliver messages. The repository has no verified zero-cost account-recovery channel, and stored email addresses are not proof of mailbox control. A secure recovery workflow must use verified delivery and maintain anti-enumeration, one-time challenges and session revocation. Raw OBD readings remain local. The SDS lists Admin IoT and the M27 telemetry cards without defining a consented remote summary. Agree on Driver-only scope or define data, consent, retention and access before adding any Admin monitoring.

## Remaining actions for every unresolved row

The row IDs below match the audit. Grouped rows share the same blocker or next action.

| Area | Audit IDs | Reason and next action |
| --- | --- | --- |
| Authentication and delivery | M-01.b, M-01.c, API.auth, TC01, TC03, TC05, IT-01 | Phone/password sign-in and challenge contracts differ and code delivery depends on provider setup. Approve returning password sign-in or verify a secure OTP delivery path with isolated accounts, including the tenth-check lock and published status codes. |
| Refresh contract | M-01.d, TC06 | The bounded replay overlap and HTTP codes differ. Approve the concurrency policy and document the approved error contract before changing session behavior. |
| Document and photo storage | M-01.g, M-02.d, API.storage | Private GridFS and short-lived MongoDB photos replace direct Firebase Storage. Approve the provider, size caps, expiry and Admin document notification scope. Verify quota and retention in isolation. |
| Reverse geocoding | M-02.a, M06, API.geocoding | Manual address and confirmed coordinates work. Approve this mode or identify a compliant reverse-lookup provider and permitted quota without new expenditure. |
| Mechanic eligibility | BR-01 | Some approved legacy mechanics have a transitional no-evidence policy. Agree a transition for those accounts and test the approved eligibility rule on real fixtures. |
| Acceptance and cancellation | M-02.g, M-02.h | Offer-centric acceptance and the retained cancellation window differ. Approve the existing contract, deadline settings and cancellation window before tightening it. |
| Routing, GPS and arrival | M-02.i, M-03.d, M-03.e, M-03.f, M09, M17, API.routing, IT-06 | External navigation, straight-line bands, offer ETA, freshness/rate limits and optional manual arrival differ. Approve the zero-cost policy. Verify near/far, stale, permission loss, backgrounding and reconnect on devices. |
| NLP response wording | M-04.c, TC14 | The result uses structured unknown and client guidance. Approve wording/shape or implement a compatible message once the contract is confirmed. Verify the exact vague prompt. |
| Text accuracy and resource quality | TC13, TC15, TEST.ai, NFR.nlp_latency | Independently labelled automotive/Urdu evaluation and the exact SDS prompts are still pending. Assess suspension/brake/fuel performance, rejection, calibration and INT8 parity. Measure Linux CPU latency, cold start and memory before choosing a hosted variant. |
| Image recognition | M-05.a, M-05.c, API.image | The external architecture differs, rights remain unresolved and hosting is blocked. Keep the existing local restriction pending license, labelled evaluation and combined memory approval. |
| Mechanic ranking | M-06.b | Deterministic weights and privacy bands differ from the planned algorithm. Obtain disposition and compare rankings on approved, blinded fixtures before changing production weights. |
| Accounting views | M-07.d, M-07.g, M26 | Charts use booked values and repair starts. Approve these semantics and the labelled temporal heatmap. Confirm a settlement ledger only if genuine payment evidence becomes available. |
| OBD scope | M-07.e, M27 | Admin telemetry is absent. Approve Driver-only M27 or design a separately consented minimal summary. Keep raw readings on-device. |
| OBD hardware and application device flow | M-09.d, TEST.device | Physical ELM327 and Android testing are deferred. Use a known BLE adapter and parked vehicle to compare readings and check disposal, plus GPS, permission, map, SOS and receipt flows. |
| SOS semantics | M-08.b, API.sos, IT-05 | SOS records and native actions do not guarantee dispatch or SMS delivery. Approve that scope and measure Admin event latency in an isolated release environment. |
| Job and review API shapes | API.create, API.bid, API.accept, API.status, API.review, API.documents, API.verify, API.socket, NFR.responses | Current endpoints, response envelopes and event names work and differ from the planning document. Freeze the accepted contract and map it into the acceptance collection. Add compatibility aliases only for a concrete consumer. |
| FCM delivery | API.fcm, TC11, IT-04 | Generic participant pushes and private Admin SOS hints use different scopes from the SDS. Approve the privacy policy and test acceptance delivery, cold start, notification permission and account switch on a test device. |
| AI boundary topology | ARC.ai | Text/estimates use the authenticated proxy, while image inference stays separately restricted. Verify production private HTTPS/credentials and document approved image scope. |
| Stack, hosting and CI | ARC.stack, ARC.hosts, ARC.ci | Real versions and Northflank topology differ from the SDS. Approve them and verify PR jobs, repo usage limits and branch protection. Create release automation only after separate authorization. |
| Data models | DATA.erd, DATA.users, DATA.mechanic, DATA.driver_relations, DATA.jobs, DATA.bids, DATA.reviews, DATA.otp, DATA.geo | The existing collections, roles, addressing and relationships differ. Review the current D4/D12 diagrams, document accepted contracts, and require a compatibility plan for any future migration. |
| Atlas and load | SEC.atlas, TEST.mongo, NFR.jobs_load | Verify IP controls, replica-set transaction races, index/TTL execution, Atlas capacity, job create p95 and 100 socket clients on isolated infrastructure. |
| Admin and transport security | SEC.admin, SEC.transport, SEC.maps | Verify production ingress, session policy, approved TLS and backup pins/rotation if mandated. Review Maps restrictions and billing policy without changing cloud settings in this task. |
| Validation, limits and logging | SEC.validation, SEC.limits, SEC.logging | Audit remaining write boundaries, compare hosted rate-limit windows and trusted-proxy behavior, and verify provider/ingress log redaction and disposition for Winston. |
| Project structure and design | NFR.structure, NFR.design_docs | Obtain original milestone screenshots or record their provenance, render current diagrams when requested, and confirm the state-management/style scope. |
| End-to-end and release acceptance | IT-02, IT-03, TEST.backend, TEST.widgets, TEST.api, NFR.release | Verify mobile bid animation/socket latency on the release stack, resolve six undefined screens, accept or replace framework-specific coverage tooling, and run the agreed API collection and Android/iOS release gates. |

## Verification and files

Exact local commands and results are recorded below. The CI definition uses standard runners, read-only checkout and no configured credentials. Real model and replica-set runs remain opt-in. The workflow was validated locally and was not triggered on GitHub.

- Backend changes cover bid persistence and projection, opportunity authorization, Admin activity/SOS endpoints, review moderation, and request/startup logging. Related changes are in `backend/src/controllers/bids.controller.js`, `backend/src/middleware/request-validation.js`, `backend/src/models/{Bid,Job,AdminLog}.js`, `backend/src/routes/{admin,sos}.routes.js`, `backend/src/services/{admin-activity,admin-jobs,assignment,review}.service.js`, `backend/src/utils/{profile-policy,access-log}.js`, `backend/src/app.js` and `backend/src/index.js`. Updated backend fixture tests are `admin`, `assignment`, `presence`, `review` and `security`.
- Flutter changes are `mobile/lib/core/constants/api_constants.dart`, `mobile/lib/core/widgets/mechanic_reviews_panel.dart`, `mobile/lib/models/{bid_model,job_request,recommendation}.dart`, `mobile/lib/services/assignment_service.dart`, `mobile/lib/providers/opportunity_controller.dart`, `mobile/lib/features/mechanic/{new_request_detail,submit_bid_screen}.dart`, `mobile/lib/features/user/{mechanics_found_screen,mechanic_profile_view,rate_review_screen}.dart`, and `mobile/test/{api_configuration_test,assignment_navigation_test,recommendation_test,review_test}.dart`.
- Admin changes are `admin/app/page.tsx`, `admin/app/analytics/page.tsx`, `admin/app/sos/page.tsx`, `admin/app/jobs/[id]/page.tsx`, `admin/lib/use-admin-sos.ts` and `admin/lib/types.ts`. Added `.github/workflows/checks.yml` and the reconstructed design diagrams.

### Backend

Run from `backend/`.

```powershell
$files = @('src/app.js','src/index.js','src/controllers/bids.controller.js','src/middleware/request-validation.js','src/models/Bid.js','src/models/Job.js','src/models/AdminLog.js','src/routes/admin.routes.js','src/routes/sos.routes.js','src/services/admin-activity.service.js','src/services/admin-jobs.service.js','src/services/assignment.service.js','src/services/review.service.js','src/utils/access-log.js','src/utils/profile-policy.js','test/admin.test.js','test/assignment.test.js','test/presence.test.js','test/review.test.js','test/security.test.js')
foreach ($file in $files) { node --check $file; if ($LASTEXITCODE) { exit $LASTEXITCODE } }
node --test test/admin.test.js test/assignment.test.js test/presence.test.js test/review.test.js test/security.test.js test/job-files.test.js test/disputes.test.js test/ai-proxy.test.js
```

Syntax passed for 20 files. The targeted backend run passed 131 tests with zero failures or skips. Tests use synthetic fixtures and loopback HTTP and sockets.

### Flutter

Run from `mobile/`. Windows verification invoked the installed Flutter snapshot with the bundled Dart executable.

```powershell
flutter test --no-pub --reporter expanded test/api_configuration_test.dart test/assignment_navigation_test.dart test/bidding_flow_test.dart test/recommendation_test.dart test/review_test.dart test/obd_test.dart
flutter analyze --no-pub --no-fatal-infos lib/core/constants/api_constants.dart lib/models/bid_model.dart lib/models/job_request.dart lib/models/recommendation.dart lib/services/assignment_service.dart lib/providers/opportunity_controller.dart lib/features/mechanic/new_request_detail.dart lib/features/mechanic/submit_bid_screen.dart lib/features/user/mechanics_found_screen.dart lib/features/user/mechanic_profile_view.dart lib/features/user/rate_review_screen.dart lib/core/widgets/mechanic_reviews_panel.dart test/api_configuration_test.dart test/assignment_navigation_test.dart test/recommendation_test.dart test/review_test.dart
```

127 tests passed. Analysis exited successfully with 12 informational diagnostics in existing UI code and zero warnings or errors.

### Admin and AI fixtures

```powershell
# In admin/
& .\node_modules\.bin\tsc.cmd --noEmit --incremental false
node node_modules/typescript/bin/tsc --target ES2022 --module commonjs --esModuleInterop --skipLibCheck --outDir ../.task-temp/sds-admin-tests test/admin-api.test.ts
node --test ../.task-temp/sds-admin-tests/test/admin-api.test.js
# In ai-service/
& '../.task-temp/ort-verify/Scripts/python.exe' -m unittest discover -s tests
```

Admin TypeScript and all 15 Admin client tests passed. The AI fixture suite ran 37 cases, with 35 passed and two real-model cases skipped. Existing missing-model and test-client warnings were emitted by test paths. Workflow YAML parsing, the read-only configuration check and `git diff --check` passed. No external workflow, browser, provider, production database or physical device verification was performed.
