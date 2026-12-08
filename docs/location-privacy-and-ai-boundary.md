# Mechanic location privacy and AI access

## Location access policy

| Surface | Identity and state | Information returned |
| --- | --- | --- |
| `GET /api/mechanics/nearby?lat=…&lng=…` | Signed-in, active and verified Driver. Up to 12 requests per minute per account, also subject to the global API limit. | `{"success":true,"data":{"availableCount":2}}`. Node checks live eligible presence and the real service radius before counting. The response contains no individual identity, coordinate, address, distance or timestamp. Unauthenticated callers receive 401 and other roles receive 403. |
| Bid, profile and assignment responses | Existing role and job access rules | Nested bid mechanic fields are explicitly allowlisted. Exact live and legacy mechanic coordinates are excluded. Configured shop addresses and the driver's assigned breakdown destination retain their existing purpose. |
| `GET /api/jobs/:id/recommendations` | Owner of the open job with eligible saved bids | Exact Haversine distance governs radius inclusion on the server. Node validates the actual scoring response, rounds each published distance up to its 0.5 km band ceiling and recomputes the published distance component and total. The UI labels it as an upper bound. Distance ties within a band can change the displayed ordering. |
| `GET /api/jobs/:id/location` | Owner, currently assigned and approved mechanic, or authorized Admin monitoring the job. Exact fixes require a confirmed, eligible assignment in `en_route`. | Latest observations bound to the job and accepted bid. Stale observations remain labelled and subject to retention limits. Cross-job and cross-account reads are rejected. The response uses `Cache-Control: no-store`. |
| Socket.IO tracking | Only the approved assigned mechanic can publish for an `en_route` job. | The publisher receives its own acknowledgement. Node reauthorizes the Driver in the owning account's personal room before emitting the precise point. Other bidders and unrelated clients do not receive it. Presence acknowledgements only echo the publishing mechanic's own fix. |

Driver Home keeps its driver marker and nearby availability count. Precise mechanic markers are shown in the authorized Live Tracking flow. Assignment, job status, arrival checks and dispatch still use the original server-validated coordinates. Aggregate count queries and bid distance bands can reveal coarse area-level information. They do not provide individual discovery coordinates or exact distances.

## Authenticated AI path

```text
Flutter ApiService (Driver JWT)
  -> Node.js /api/ai/diagnose/text and /api/ai/estimate
  -> FastAPI /diagnose/text and /estimate (X-Internal-API-Key)

Driver job owner -> Node.js /api/jobs/:id/recommendations
  -> FastAPI /recommend (X-Internal-API-Key)
```

`POST /api/ai/diagnose/text` accepts JSON `{"text":"…"}` with one non-blank field of at most 2,000 Unicode code points and a 32 KiB uncompressed body cap. `GET /api/ai/estimate?fault_class=dead_battery` accepts one query value of at most 64 characters. Both are limited to 30 requests per minute per authenticated Driver and also use the normal global API limiter. Text and estimate upstream deadlines are 8 and 3 seconds. The Node client disables redirects, caps request and response sizes, and never forwards the mobile bearer token. A bounded 128-entry memory cache reuses successful text results for the same driver and trimmed input for 60 seconds. Responses are marked no-store. AI failures return 503 so manual diagnosis and ordinary bid handling remain available. The DistilBERT output, confidence threshold and cost contract are unchanged.

FastAPI fails closed on protected routes when the internal key is absent or malformed, and rejects missing, incorrect or duplicate credentials when configured. Public `/health` and `/ready` expose only status. The existing ColCar development path remains opt-in, direct loopback only and independent of the internal credential. No image proxy or hosted image route was added.

## Local startup

Set a random base64url or hex `INTERNAL_API_KEY` of 32–128 characters in both process environments. For a clean shell on Windows, generate it without printing it, and start both services from that environment or inherit it into two child terminals.

```powershell
$env:INTERNAL_API_KEY = python -c "import secrets; print(secrets.token_hex(32))"
$env:AI_SERVICE_URL = 'http://127.0.0.1:8000'
```

Start FastAPI with `python -m uvicorn main:app --app-dir ai-service --host 127.0.0.1 --port 8000 --workers 1` from the repository root using the existing AI dependencies and local model files. In `backend/`, start Node with `npm start` and the existing isolated MongoDB/JWT configuration. Set Flutter's `ONRAASTA_SERVER_URL` to the Node base URL. Set `ONRAASTA_AI_URL` only for the existing local ColCar workflow. Supply the internal key to server processes only.

## Future Northflank setup

Use the existing Node and FastAPI services. In their runtime secret settings, set the same generated `INTERNAL_API_KEY` on only those two services. Set Node's `AI_SERVICE_URL` to the verified HTTPS AI origin. The transport allows HTTP only for loopback development. Prefer an existing private TLS origin where supported. If the existing project only has a plain private service address, use the existing Northflank-managed HTTPS ingress with the application key required on every inference request. Northflank-managed public TLS terminates at its edge. Private port visibility alone is not proof of encryption. Confirm ingress, log redaction and status probes before exposing the services. [Northflank runtime secrets](https://northflank.com/docs/v1/application/secure/inject-secrets) · [Northflank ports](https://northflank.com/docs/v1/application/network/configure-ports) · [Northflank networking](https://northflank.com/docs/v1/application/network/networking-on-northflank)

Keep image models disabled on hosted FastAPI. Validate the authorized model mount and memory budget separately. Configure `/health` for liveness and `/ready` for model readiness. Roll out coordinated Flutter/Node/AI versions, then verify anonymous AI requests fail, authenticated Node inference succeeds and signed-in discovery only exposes counts. No live Northflank settings or services were accessed or changed for this implementation. [Northflank health checks](https://northflank.com/docs/v1/application/observe/configure-health-checks)

## Focused verification

The local P0 verification passed 95 backend tests, 34 FastAPI tests and 98 Flutter tests. The backend reused fixture-based data and a loopback FastAPI process with the existing INT8 artifact. No checks contacted the OnRaasta deployment.

- `backend/test/ai-proxy.test.js` checks the auth and rate gates, request bounds, per-account reuse, invalid/missing internal auth, timeout with an ongoing upstream response, failed upstream and redirect rejection.
- `backend/test/presence.test.js`, `tracking.test.js`, `lifecycle.test.js` and `recommendation.test.js` cover location scope and sanitized fields, radius/score behavior, socket isolation and life-cycle recovery. With `ONRAASTA_TEST_AI_HTTP=true` and `ONRAASTA_TEST_REAL_MODELS=1`, the loopback integration runs actual FastAPI behind Node. The existing INT8 model returned `flat_tire` with confidence `0.8471689377611075` for the local test fixture.
- `ai-service/tests/test_internal_access.py` checks protected endpoints with valid, invalid, missing and duplicate credentials. Existing tested paths cover real FP32 and INT8 inference and the unchanged local image restriction. Flutter tests verify that the app uses the Node session for text and estimates.
