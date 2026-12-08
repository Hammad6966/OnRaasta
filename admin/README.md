# OnRaasta Admin

## Local setup

Run the existing Node backend on port 5000 against an isolated development database. Use an active, verified Admin account provisioned through the backend's existing Admin setup. Next.js uses `NEXT_PUBLIC_ADMIN_API_URL`; the local default is `http://localhost:5000/api/admin`. Put a different local URL in an untracked `admin/.env.local` if needed.

Use `backend/.env.example` as the local configuration reference and allow `http://localhost:3000` in the backend's `CORS_ORIGINS`. Account, evidence, SOS, administrative cancellation and dispute writes use MongoDB transactions. The existing `node src/scripts/seed_admin.js` command in `backend/` reads `MONGO_URI`, `ADMIN_EMAIL`, `ADMIN_PHONE` and `ADMIN_PASSWORD`. Supply local fixture values through the environment.

```powershell
# In backend/
npm start
# In a separate terminal in admin/
npm run dev
```

Run the command from `admin/` and open [localhost:3000](http://localhost:3000). The dashboard stores the short-lived Admin token in the current tab session. The backend checks the signature, current role, account activity and verification for protected requests.

## Pages and endpoints

| Page | Admin API paths relative to `/api/admin` | Function |
|---|---|---|
| `/login` | `POST /login` | Rate-limited Admin sign-in |
| `/` | `GET /stats`, `/jobs-chart`, `/faults-chart`, `/recent-jobs` | Drivers, mechanics, eligible approvals, pending profile and document decisions, assigned active jobs, completed and cancelled jobs, active disputes and SOS, and recorded ratings |
| `/users` | `GET /users`, `GET /users/:id`, `PATCH /users/:id/status`, `GET /audit-logs` | Search, filters, pagination, account inspection, suspension and reactivation |
| `/verification` | `GET /verification`, `PATCH /verification/:mechanicId`, `GET /verification/:mechanicId/documents`, `POST /verification/:mechanicId/documents/review`, `GET /documents/:id` | Approval and evidence queues, private previews, reasoned reviews and approval decisions |
| `/jobs`, `/jobs/:id` | `GET /jobs`, `GET /jobs/:id` | Read-only service history, assigned mechanic, milestones, saved estimates, agreed prices, bids, booked commission and driver reviews |
| `/disputes` | `GET /disputes`, `GET /disputes/:id`, `PATCH /disputes/:id/review`, `PATCH /disputes/:id/resolve` | Filter and page cases, inspect jobs and bids, start review, record a decision and explanation, and inspect the audit history |
| `/sos` | `GET /sos`, `GET /sos/:id`, `PATCH /sos/:id/resolve` | Authorized active, cancelled and resolved alerts. Socket.IO `/admin` events are refresh hints. |
| `/analytics` | `GET /stats` | Overall and monthly booked amounts, commission and mechanic net |

Job listings accept full `id`, `status`, UTC `from` and `to` dates and `page`/`limit`. Job detail paginates bids with the same page and limit parameters. Both cap pages at 200 and rows per page at 50. `active` on the Admin monitor denotes `accepted`, `en_route`, `arrived`, `in_progress` and `disputed`. Pending and bidding requests have separate filters. Disputes block normal completion and cancellation until an Admin decides the case. [Dispute procedures](../docs/dispute-resolution.md)

Account and approval changes require a reason and the current revision. Document evidence is private, available only through authenticated previews, and has a separate recorded review and revision. Approval uses the existing account policy and notification workflow. Suspension revokes access without altering historical jobs or reviews. No account deletion was added.

The job monitor has no mutation controls. The existing administrative cancellation through `PATCH /api/jobs/:id/status` requires a reason for a nonterminal cancellation and writes the Admin identity, previous status and reason to the audit log in the same transaction as the status change. Historical cancellations may lack that detail. Driver and mechanic transitions keep their existing rules. SOS resolution still requires a reason and an authorized Admin and creates its own audit record. OnRaasta records SOS reports and provides no public emergency dispatch.

Financial totals use only valid persisted completion snapshots, with inaccurate or missing legacy snapshots counted as excluded. The agreed bid, saved indicative estimate and completed booked commission are separate fields. Amounts are tracked in integer paisa, and bookings do not establish payment or settlement. The app has no payment ledger or payment gateway. Monthly data groups dated completions in UTC and excludes undated completions from the month buckets while counting them in the overall totals.

## Verification and limitations

The [SDS audit](../docs/SDS_REQUIREMENTS_AUDIT.md) tracks Admin coverage and remaining gaps. The dispute checks use isolated database fixtures and Admin client tests. Cypress requires a configured test backend and explicit fixture credentials.

```powershell
# In backend/
node --test test/admin.test.js test/lifecycle.test.js test/security.test.js test/uploads.test.js test/safety.test.js test/accounting.test.js
node --test test/notifications.test.js
# In admin/
node node_modules/typescript/bin/tsc --noEmit --incremental false
node node_modules/typescript/bin/tsc --target ES2022 --module commonjs --esModuleInterop --skipLibCheck --outDir ../.task-temp/admin-review test/admin-api.test.ts
node --test ../.task-temp/admin-review/test/admin-api.test.js
```
