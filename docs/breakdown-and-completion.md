# Breakdown location, photos, receipts and reviews

This workflow covers the corrected marker and photo grid in SDS D5/M06, service-history receipt download in §4.1, and the successful-review confirmation in M11. The original SDS is unchanged.

## Breakdown location

Driver GPS supplies the first pin when available. The Driver can tap the existing Google map, drag the pin, enter decimal coordinates, or choose **Use GPS point**. The GPS accuracy indicator helps the Driver decide whether to adjust the pin. A retry updates the GPS reading and leaves an already selected point in place. Permission denial, disabled location services and missing GPS leave manual entry available. The initial map viewport does not submit as a location. **Find Mechanics** first presents the selected coordinates and optional address or landmark for confirmation.

The server validates latitude and longitude as finite numbers within geographic bounds and accepts a plain-text address. The stored Job location drives the same service-radius and Haversine checks, dispatch, and authorized navigation. The app keeps the existing map configuration. Reverse geocoding has no configured provider. Google's REST service requires billing setup even within usage allowances, and the app makes no public geocoding requests. The manual address and coordinate fallback requires SDS disposition. [Google Maps Geocoding billing](https://developers.google.com/maps/documentation/geocoding/usage-and-billing)

## Photos

The Driver can preview and remove up to three local picks before submission. The job is created on its own, then the selected slots upload to that job. Retries target the same job and slot. If an optional upload fails, the Driver can continue with the saved request. Image diagnosis remains a separate development-only action with its existing loopback restriction.

The backend accepts one still JPG, PNG or WebP per upload, up to **5 MiB**, **4,096 pixels per side**, and **12 megapixels**. Sharp decodes and normalizes orientation, downsizes to at most 1,200 pixels per side, and re-encodes to JPEG with metadata omitted, including EXIF GPS. Stored bytes are capped at **384 KiB per photo**, or **1,152 KiB per job** before database overhead. Photo processing is limited to two simultaneous decodes per backend process, with at most eight upload attempts per account per minute through the existing rate-limiter pattern.

The existing MongoDB database stores each bounded photo in one `JobPhoto` record with a generated ID, job ID, uploader, slot and expiry. A transactional job write controls mutations and the database enforces a unique job/slot pair. This uses the same durable database as the job while avoiding container disk and separate attachment chunk cleanup. Photos expire 14 days after their last upload. Reads hide expired entries immediately, and MongoDB TTL removes them asynchronously. Total storage depends on usage during that window and must be checked before rollout. Legacy photo URLs stay in existing records and are excluded from job projections. New requests use private uploads.

The active owning Driver can upload or delete while the job accepts changes. The Driver, the currently approved Mechanic on the confirmed assignment, and authorized Admins can read current photos. Disputed, expired and terminal jobs reject mutations. The job files screen and Admin job detail retrieve private binaries with authentication. No image bytes or links are published to nearby mechanics.

## Receipt and review

Eligible completed jobs with a consistent accepted bid can produce a PDF through the authenticated backend. It shows a stable receipt ID, job/accepted bid ID, date, participant names, service description and itemized PKR amounts from the completed booking snapshot when available. It falls back to recorded agreed pricing for older jobs and labels any unavailable amounts. Commission and mechanic net appear for the assigned Mechanic and Admin where a valid completion snapshot exists. The existing integer-paisa and 15% commission rules are reused. The PDF reports payment status as unverified and has no settlement effect. A job cancelled through a Driver-favouring dispute cannot generate a receipt.

Flutter users can share or save the PDF through the platform share sheet without broad storage permissions. Admins can download it from job detail. The current PDF font supports Western text and substitutes unsupported characters. The full stored description remains visible in the app. [PDFKit package and license](https://www.npmjs.com/package/pdfkit)

The existing completed-job review form confirms before submitting. Leaving the confirmation restores the editable form. A dedicated screen appears after server-acknowledged success. Failed submissions keep stars, tags and comments for retry. Owner eligibility, transactional duplicate prevention, rating aggregation and the completed-only rule remain in force.

## API and configuration

| Path | Function |
| --- | --- |
| `POST /api/jobs` | Save the validated confirmed pin and optional address. New photo URLs are rejected. |
| `GET /api/jobs/:id/photos` | List current photo IDs and slots for an authorized participant or Admin. |
| `PUT /api/jobs/:id/photos/slots/:slot` | Owning Driver attaches or replaces slot 0, 1 or 2 with multipart field `file`. |
| `GET /api/jobs/:id/photos/:photoId` | Retrieve a private JPEG from the specified job. |
| `DELETE /api/jobs/:id/photos/:photoId` | Owning Driver removes a photo while edits remain allowed. |
| `GET /api/jobs/:id/receipt` | Download an authorized completed-job PDF. |
| `GET /api/admin/jobs/:id/photos`, `GET /api/admin/jobs/:id/photos/:photoId`, `GET /api/admin/jobs/:id/receipt` | Admin-authenticated client adapters for the same reads. |
| `POST /api/jobs/:id/review` | Existing completed-job review endpoint with confirmation handled in Flutter. |

No new environment variables, storage provider or billing account are required. Use the existing Node service and a transaction-capable MongoDB replica set. The boot sequence creates the photo collection and indexes automatically in normal write mode. Install dependencies from the updated lockfile. Before deployment, verify startup index permissions, TTL deletion, the Northflank upload limit and Atlas storage headroom against isolated infrastructure. Physical tests still need to cover map tiles, real location accuracy and denial, image picks, native PDF sharing, and screen behavior. Admin browser and hosted persistence were outside the fixture checks.

## Verification commands

From `backend/`:

```powershell
$files = @('src/models/JobPhoto.js','src/services/job-photo.service.js','src/services/job-receipt.service.js','src/controllers/jobs.controller.js','src/index.js','src/middleware/request-validation.js','src/routes/jobs.routes.js','src/routes/admin.routes.js','src/services/assignment.service.js','test/job-files.test.js','test/fixtures.js','test/presence.test.js','test/security.test.js')
foreach ($file in $files) { node --check $file; if ($LASTEXITCODE) { exit $LASTEXITCODE } }
node --test test/job-files.test.js test/presence.test.js test/security.test.js test/lifecycle.test.js test/disputes.test.js test/review.test.js test/accounting.test.js test/admin.test.js
node --check src/services/job-photo.service.js
node --check test/job-files.test.js
node --test test/job-files.test.js
node --test test/tracking.test.js test/ai-proxy.test.js
node --check src/models/Job.js
node -e "const Job = require('./src/models/Job'); if (Job.schema.path('photos').options.select !== false) process.exit(1); console.log('Legacy photo URLs excluded from default Job projections')"
```

Syntax checks passed for all 14 JavaScript files. The initial backend regression run passed 157 tests. The final photo/receipt run passed all four focused tests, including removal of synthetic GPS EXIF and extraction of the generated PDF's payment wording and role-scoped lines. The tracking/AI boundary regression passed all 30 tests. The legacy photo field projection check passed.

From `mobile/` (the Windows runs invoked Flutter via the installed Dart executable and Flutter tool snapshot):

```powershell
flutter test --no-pub --reporter expanded test/breakdown_handoff_test.dart test/review_test.dart test/history_test.dart test/lifecycle_navigation_test.dart test/job_dispute_test.dart
flutter test --no-pub --reporter expanded test/job_files_test.dart
flutter analyze --no-pub --no-fatal-infos lib/main.dart lib/services/job_files_service.dart lib/features/shared/job_files_screen.dart lib/core/widgets/history_job_card.dart lib/features/user/report_breakdown_screen.dart lib/features/user/job_in_progress_screen.dart lib/features/mechanic/active_job_screen.dart lib/features/user/rate_review_screen.dart test/breakdown_handoff_test.dart test/review_test.dart test/job_files_test.dart
```

From `admin/`:

```powershell
& .\node_modules\.bin\tsc.cmd --noEmit --incremental false
```

The five Flutter files passed 98 tests, and the separate mobile job-files checks passed both tests. Final targeted Dart analysis exited successfully with two existing deprecation notices and no warnings or errors. Admin TypeScript and `git diff --check` passed. All vehicle photos, GPS values and billing entries in the tests are synthetic. Fixtures use authenticated loopback requests, simulated database transactions and local in-memory image processing. Physical GPS, a browser deployment, remote storage, a production replica set and actual payment remain unverified.

## Implementation files

- Created `backend/src/models/JobPhoto.js`, `backend/src/services/job-photo.service.js`, `backend/src/services/job-receipt.service.js`, `backend/test/job-files.test.js`, `mobile/lib/services/job_files_service.dart`, `mobile/lib/features/shared/job_files_screen.dart`, `mobile/test/job_files_test.dart` and this guide.
- Updated backend `package.json`, `package-lock.json`, `src/controllers/jobs.controller.js`, `src/index.js`, `src/middleware/request-validation.js`, `src/models/Job.js`, `src/routes/jobs.routes.js`, `src/routes/admin.routes.js`, `src/services/assignment.service.js`, and tests `fixtures.js`, `presence.test.js` and `security.test.js`.
- Updated Flutter `lib/main.dart`, `lib/core/widgets/history_job_card.dart`, screens `report_breakdown_screen.dart`, `rate_review_screen.dart`, `job_in_progress_screen.dart` and `active_job_screen.dart`, and tests `breakdown_handoff_test.dart` and `review_test.dart`.
- Updated Admin `app/jobs/[id]/page.tsx` and the affected [SDS audit rows](SDS_REQUIREMENTS_AUDIT.md).
