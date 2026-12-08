# Dispute resolution

SDS §4.5 and Appendix E.2 allow the Driver to raise a dispute during `InProgress`. A decision in favour of the Mechanic completes the job, and a decision in favour of the Driver cancels it. SDS §5.2 specifies one case per job and the states `open`, `under_review` and `resolved`. M25 is the Admin decision screen, and M22 includes dispute counts.

## Workflow and access

- The Driver opens **Raise dispute** from the active repair screen or job history, enters a 3–120 character reason and 3–2,000 character description, and confirms. The server requires the current owning Driver, a genuine confirmed assignment and an in-progress job. Filing creates the case and moves the job to `disputed` in a single transaction. Each job has at most one case for its lifetime.
- The Driver and currently approved assigned Mechanic can view the case through their job or an inbox notification. The case shows the reason, description, status and final explanation. Participant responses omit Admin identities and case audit records. The Mechanic's SDS workflow is read-only.
- An authorized Admin opens **Disputes**, filters and pages through cases, and inspects job context, the accepted bid, participant names and IDs, and previous Admin actions. Starting review records the acting Admin and time. A currently authorized Admin can resolve an under-review case with a decision and a 3–500 character explanation. Review ownership, evidence attachments, appeals and automatic timeouts are outside the specified workflow.
- The server guards `open → under_review → resolved` and records the previous and next job and case states, reason, acting Admin and time. Resolution, job state and any booking commit with the audit entry. Ordinary completion and cancellation return a conflict on a disputed job. Concurrent requests can succeed only once. Archived case access remains tied to the job relationship and current account authorization.

## API

| Endpoint | Authorized behavior |
| --- | --- |
| `POST /api/disputes` | Owner submits `{jobId, reason, description}`. Returns 201 on persisted filing and 409 for ineligible or already-disputed jobs. |
| `GET /api/disputes/job/:id` | Owner or approved assigned Mechanic receives `{dispute, canRaise}`. Eligible Drivers can open the form when the case is null. |
| `GET /api/admin/disputes` | Admin filters by `status`, with `page` up to 200 and `limit` up to 50. Defaults are page 1 and 20 rows. |
| `GET /api/admin/disputes/:id` | Admin reads case details, job, accepted bid, minimal participant identity and audit history. |
| `PATCH /api/admin/disputes/:id/review` | Admin starts review of an open case with an empty body. |
| `PATCH /api/admin/disputes/:id/resolve` | Admin submits `{decision: "driver" | "mechanic", explanation}`. Already decided or out-of-order actions return 409. |

`GET /api/admin/stats` exposes `activeDisputes` as the count of open and under-review cases. Dispute reads are private and non-cacheable. Existing job and location authorization rules still apply.

## Accounting and notifications

A Mechanic decision uses the existing completed-job accounting snapshot and 15% booked commission. A Driver decision cancels the job with `closureReason=dispute_resolved` and creates no completion booking. The original accepted bid remains available as the agreement record. Reviews follow the existing completed-job rule. The decision records no payment, refund, adjustment or settlement execution.

Following a successful commit, OnRaasta sends participant inbox events `dispute_open`, `dispute_under_review` and `dispute_resolved`. Delivery uses the existing recipient-scoped persistence, deduplication keys, personal Socket.IO room and best-effort FCM. Notification content contains no case narrative, participant details or financial decision. Job status hints trigger an authenticated reload. A failed notification cannot reverse a committed case.

## Local setup and rollout

Use the existing backend and Admin [local setup](../admin/README.md) against an isolated MongoDB replica set that supports transactions. No dispute-specific environment variables are required. Startup creates the Dispute collection and its unique job/index definitions before accepting writes. Coordinate the backend, Flutter and Admin rollout so clients recognize the added job status. Verify replica-set write conflicts, the unique index, Admin browser interactions and physical notification delivery before release. The local concurrency tests use a deterministic transactional fixture.

## Focused verification

From `backend/`:

```powershell
$files = @('src/models/Dispute.js','src/services/dispute.service.js','src/routes/disputes.routes.js','src/app.js','src/routes/admin.routes.js','src/index.js','src/models/Job.js','src/models/AdminLog.js','src/middleware/request-validation.js','src/services/job-lifecycle.service.js','src/services/assignment.service.js','src/services/history.service.js','src/services/admin-jobs.service.js','test/fixtures.js','test/admin.test.js','test/disputes.test.js')
foreach ($file in $files) { node --check $file; if ($LASTEXITCODE) { exit $LASTEXITCODE } }
node --check src/routes/disputes.routes.js
node --check test/disputes.test.js
node --test --test-reporter dot test/disputes.test.js
node --test --test-reporter dot test/disputes.test.js test/lifecycle.test.js test/accounting.test.js test/admin.test.js test/assignment.test.js test/tracking.test.js test/presence.test.js test/ai-proxy.test.js test/review.test.js test/notifications.test.js
```

Syntax passed for all 16 JavaScript files. The final backend run passed 171 tests, including six dispute tests. Fixtures cover participant authorization, invalid payloads, races, both decisions, accounting, audit rollback and notification isolation.

From `mobile/`, using the installed Flutter SDK:

```powershell
flutter test --no-pub --reporter expanded test/job_dispute_test.dart test/assignment_recovery_test.dart test/lifecycle_navigation_test.dart test/history_test.dart test/notification_controller_test.dart
flutter analyze --no-pub --no-fatal-infos lib/features/shared/job_dispute_screen.dart lib/main.dart lib/models/booking_arguments.dart lib/core/widgets/status_badge.dart lib/core/widgets/history_job_card.dart lib/features/user/job_in_progress_screen.dart lib/features/user/live_tracking_screen.dart lib/features/mechanic/active_job_screen.dart lib/features/shared/notifications_screen.dart lib/providers/assignment_controller.dart test/job_dispute_test.dart test/lifecycle_navigation_test.dart
```

From `admin/`:

```powershell
& .\node_modules\.bin\tsc.cmd --noEmit --incremental false
node node_modules/typescript/bin/tsc --target ES2022 --module commonjs --esModuleInterop --skipLibCheck --outDir ../.task-temp/admin-disputes-review test/admin-api.test.ts
node --test ../.task-temp/admin-disputes-review/test/admin-api.test.js
```

The Windows Flutter checks invoked the Flutter tool snapshot with the SDK's bundled Dart executable.

Flutter passed 76 tests, including three dedicated dispute widgets. The final targeted analysis passed with zero errors, zero warnings and four existing informational deprecations across the status badge and job-progress files. Admin TypeScript passed, and all 15 Admin API client tests passed. `git diff --check` passed. Browser, physical device, live FCM and live MongoDB replica-set tests were outside the local run.

## Implementation files

- Created `backend/src/models/Dispute.js`, `backend/src/routes/disputes.routes.js`, `backend/src/services/dispute.service.js`, `backend/test/disputes.test.js`, `mobile/lib/features/shared/job_dispute_screen.dart`, `mobile/test/job_dispute_test.dart` and this guide.
- Updated backend `src/app.js`, `src/index.js`, `src/routes/admin.routes.js`, `src/middleware/request-validation.js`, models `Job.js` and `AdminLog.js`, services `admin-jobs`, `assignment`, `history` and `job-lifecycle`, and tests `admin.test.js` and `fixtures.js`.
- Updated Flutter `lib/main.dart`, `lib/models/booking_arguments.dart`, `lib/providers/assignment_controller.dart`, widgets `history_job_card.dart` and `status_badge.dart`, screens `active_job_screen.dart`, `job_in_progress_screen.dart`, `live_tracking_screen.dart` and `notifications_screen.dart`, and `test/lifecycle_navigation_test.dart`.
- Updated Admin `app/disputes/page.tsx`, `app/jobs/page.tsx`, `app/jobs/[id]/page.tsx`, `app/layout.tsx`, `app/page.tsx`, `lib/types.ts` and `README.md`.
- Updated [the affected SDS audit entries](SDS_REQUIREMENTS_AUDIT.md) and [job lifecycle documentation](registration-and-job-lifecycle.md).
