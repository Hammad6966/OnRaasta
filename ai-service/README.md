# OnRaasta text diagnosis

See [ColCar image diagnosis](IMAGE_DIAGNOSIS.md) for the separate local-development photo workflow.
See [AI optimization and deployment](../docs/AI_OPTIMIZATION_AND_DEPLOYMENT.md) for the Northflank resource gate, pinned artifacts and Windows A/B results.

## Indicative repair costs and bid recommendations

`GET /estimate?fault_class=flat_tire` reads the version-controlled [cost catalog](data/cost_ranges.json). The same catalog supplies the existing text diagnosis response. Entries are checked at startup for integer PKR amounts, nonnegative bounds and minimum ≤ maximum. Manual fault selections and confirmed image suggestions can request the estimate independently of model availability. Unsupported faults return an unavailable range from `/estimate`. The existing text diagnosis response retains its legacy `unknown` range for compatibility, while the app only displays the text estimate for an accepted known suggestion.

The numbers are existing provisional project values. Their original market source, collection date and regional validity could not be verified. The catalog is generic across vehicle types. Vehicle records preserve the selected make, model and year, while the catalog contains no pricing modifiers for hatchbacks, sedans, SUVs or any other type. There are no supported labour or parts splits in these ranges. Actual mechanic bids itemize labour and parts and determine the agreed total. The existing 15% commission is calculated from the agreed total at completion and deducted from mechanic net. The estimate adds no commission surcharge and does not enter accounting.

| Fault | Indicative PKR |
|---|---:|
| Flat tyre | 500–1,500 |
| Dead battery | 800–3,000 |
| Engine overheating | 2,000–15,000 |
| Oil leak | 1,000–8,000 |
| Brake failure | 2,000–12,000 |
| Transmission issue | 5,000–50,000 |
| Electrical fault | 1,000–10,000 |
| Fuel problem | 500–5,000 |
| AC fault | 2,000–20,000 |
| Suspension issue | 3,000–25,000 |
| Coolant leak | 1,000–8,000 |

### How bids are ranked

The deterministic `weighted_rules_v1` score is `0.35 × skill + 0.25 × distance + 0.25 × rating + 0.15 × price`. All four components are in `[0,1]`. The [ranking configuration](data/recommendation_policy.json) supplies weights and scales. FastAPI validates the configuration, returns the effective weights and scales to Node, and Node verifies the returned factors and total. Flutter uses the returned weights to validate the score. Older responses without a scoring policy use the legacy defaults.

| Component | Default normalization |
|---|---|
| Skill | 1 for a declared match in the fault-to-skill map, 0.5 for a general mechanic fallback on a known fault, 0 otherwise. Where the map explicitly lists General Mechanic, it is a full match. |
| Distance | `max(0, 1 − straight-line distance / 15)` at the default scale. The server uses real Haversine distance for eligibility and verification. The API publishes the upper end of a 0.5 km band and recalculates the exposed score from it. |
| Rating | `(stars / 5) × min(reviewCount / 5, 1)`. Node uses persisted reviews only. Zero reviews or a missing/invalid rating contribute 0. The app displays the original rating and count when available. Five reviews is a provisional reliability cutoff. |
| Price | `max(0, 1 − bidTotalPaisa / 5,000,000)`. Uses validated, itemized pending bids for the same job. |

Scores are rounded to 12 decimal places and sorted descending, with ascending bid ID as the deterministic tie-breaker. Node limits scoring to pending bids on the driver's open job that have valid prices and current foreground GPS inside the mechanic's configured radius. It rechecks the authenticated, active, verified account and approved mechanic profile using the existing presence policy. Missing and stale GPS, offline or unapproved mechanics, and invalid prices stay out of the ranking. An explicitly selected known fault takes precedence. Unknown and low-confidence saved AI predictions supply no skill match. An eligible offer with no declared skill match can still be shown, and drivers can manually select real bids when ranking is empty or unavailable.

### Reproducible synthetic results

`test_recommend.FormulaTests.test_synthetic_ranking_scenarios` reports the synthetic bid IDs and scores below. Node fixtures additionally exercised unavailable and unapproved profiles, revoked verification, missing and stale location, review counts, invalid prices and the live Node-to-FastAPI contract.

| Scenario | Observed ranked bids |
|---|---|
| Battery with multiple qualified, distant, unrated and incompatible bids | Closest qualified **2 (0.929968)**, distant 5-star **3 (0.831708)**, unrated qualified **5 (0.711435)**, nearby incompatible **4 (0.623500)**. Bid 6 was outside its radius. |
| Brakes with the same nearby offers | Brake-skilled **4 (0.973500)**, battery-skilled **2 (0.579968)** and **3 (0.481708)**. |
| Equal scores | **8**, then **9**, both **0.948500**. |
| Eligible offer without a suspension skill match | **4 (0.623500)**, with zero skill credit. |
| Empty eligible set | `[]`. |

The ranking is a rules-based aid. The weights, rating cutoff, quote comparability, and generic cost ranges still need validation with representative Pakistani repair records and consented usage data. The SDS source document was unavailable in this checkout. Road distance, live market pricing and vehicle-specific repair multipliers are outside the current implementation.

The FastAPI service runs the fine-tuned multilingual DistilBERT export on the ONNX Runtime CPU provider. It loads one tokenizer and one selected model per process, then checks them with a startup inference. The export uses the original cased tokenizer, special tokens, and a 128-token limit. The service trims outer whitespace and preserves language, spelling and casing.

`POST /diagnose/text` accepts `{"text":"..."}` and returns the existing `fault_class`, `confidence`, `cost_range`, and `skill_required` fields. Confidence is the top softmax score. Explicit `unknown` predictions and known predictions below 0.65 return `unknown` with the existing generic cost and skill mapping. A rejected score is still the top model score, which may correspond to a rejected known class. Flutter displays “Could not determine” and offers manual selection. A known suggestion is attached to a job only after the user confirms it. A manually selected category is stored in the optional `faultClass` field and used for mechanic skill matching without an AI score or estimate. The description-only path remains available.

## Local startup

From the repository root in PowerShell with Python 3.11 or 3.12:

```powershell
python ai-service/extract_diagnosis_model.py ml-training/artifacts/onraasta-fault-model.zip
python ai-service/model_artifacts.py ai-service/model-artifacts --variant int8
python -m venv ai-service/.venv
& ai-service/.venv/Scripts/python.exe -m pip install -r ai-service/requirements.txt
$env:INTERNAL_API_KEY = python -c "import secrets; print(secrets.token_hex(32))"
& ai-service/.venv/Scripts/python.exe -m uvicorn main:app --app-dir ai-service --host 127.0.0.1 --port 8000 --workers 1
```

Extraction verifies each selected ZIP member while streaming it to a staging directory. It publishes a new directory on success, rejects duplicate or oversized members, and refuses to overwrite an existing package. Pass `--variant int8` or `--variant fp32` to extract a single variant. The verified ZIP, PyTorch training files, and both extracted graphs stay outside Git.

```text
ai-service/model-artifacts/
  labels.json
  metadata.json
  tokenizer.json
  model.int8.onnx
  model.onnx
```

| Environment variable | Local default | Purpose |
|---|---|---|
| `ONRAASTA_DIAGNOSIS_MODEL_DIR` | `ai-service/model-artifacts` beside the service code | Directory containing the selected package |
| `ONRAASTA_DIAGNOSIS_VARIANT` | `int8` | Provisional low-memory candidate. Set `fp32` for the reference |
| `ONRAASTA_DIAGNOSIS_PROFILE` | `low-memory` for INT8, `reference` for FP32 | Low-memory disables the ONNX CPU arena and memory pattern. Both use the same graph optimizations and scoring policy. |
| `ONRAASTA_DIAGNOSIS_THREADS` | `1` | ONNX intra-op threads, 1–16 |
| `ONRAASTA_DIAGNOSIS_CONCURRENCY` | `1` | Maximum simultaneous predictions per process, 1–8 |
| `TOKENIZERS_PARALLELISM` | `false` | Keep tokenizer work within the CPU budget. |

Restart the service after changing settings or replacing artifacts. The checked-in manifest pins the SHA-256 of each released file. Saturation returns HTTP 503 with `Retry-After: 1`, without queueing inference. The slot stays occupied if its requesting task cancels before native inference finishes. Missing or invalid model files and inference failures return HTTP 503 for valid diagnosis input. A malformed, blank or over-2,000-character description returns HTTP 422. Bodies above 32 KiB return HTTP 413. `GET /health` checks process liveness and remains HTTP 200 without a model. `GET /ready` reports whether the selected model passed startup loading and warm-up, returning HTTP 503 when unavailable. Estimate and recommendation requests remain independent of model availability.

```powershell
Invoke-RestMethod http://127.0.0.1:8000/ready
Invoke-RestMethod http://127.0.0.1:8000/diagnose/text -Method Post -Headers @{'X-Internal-API-Key'=$env:INTERNAL_API_KEY} -ContentType 'application/json' -Body '{"text":"The air pressure is gone from my front tyre after I drove over a nail."}'
```

Set the same `INTERNAL_API_KEY` for Node and FastAPI. Node uses `AI_SERVICE_URL` for text diagnosis, estimates and ranking. Flutter uses its normal `ONRAASTA_SERVER_URL` and authenticated session for those requests. Its `ONRAASTA_AI_URL` define is only for the local ColCar path. [Local and Northflank setup](../docs/location-privacy-and-ai-boundary.md)

## Measured Kaggle results

The model trained for three epochs and 450 steps in 146.99 seconds on 6,000 synthetic descriptions. The train, validation and test splits contain 4,800, 600 and 600 rows. The separately drafted challenge set contains 56 examples. The evaluated languages are English, Urdu script, Roman Urdu and mixed. The values below come from the supplied Kaggle archive.

| Measure | FP32 reference | INT8 candidate |
|---|---:|---:|
| Validation accuracy | 64.50% | 61.83% |
| Test accuracy / macro F1 | 79.67% / 76.54% | 73.83% / 71.25% |
| Challenge accuracy | 76.79% | 73.21% |
| Accepted test accuracy / test coverage at 0.65 | 82.53% / 76.33% | 83.19% / 59.50% |
| Accepted challenge accuracy | 85.37% | 87.50% |
| Challenge negative rejection | 75.00% | 91.67% |
| Graph size | 541,466,546 bytes | 135,757,395 bytes |
| Kaggle sampled peak RSS | 849,625,088 bytes | 294,699,008 bytes |
| Kaggle CPU p50 / p95 | 33.40 / 39.71 ms | 19.11 / 24.42 ms |
| Raw / policy parity with PyTorch, 104 samples | 100% / 100% | 91.35% / 78.85% |

Both variants had **zero suspension recall** on the synthetic held-out test set. INT8 brake failure recall was **60%** versus **94%** for FP32. INT8 fuel problem recall was **38%**. The scores are uncalibrated softmax outputs. Independent automotive and bilingual reviews and real-world diagnostic evaluation remain pending. INT8 is a provisional development candidate. Production approval and cloud memory compatibility remain open.

## Verification and future deployment

To run the focused API and local measurement suite from the repository root, install `httpx==0.27.2` and `psutil==7.0.0` into the local verification environment in addition to the service requirements. Each benchmark is a fresh process with 100 warmed batch-one in-process HTTP requests by default, plus separate long requests and a concurrency burst. Latency includes FastAPI routing and serialization.

```powershell
$env:PYTHONPATH = 'ai-service'
$env:ONRAASTA_TEST_REAL_MODELS = '1'
& ai-service/.venv/Scripts/python.exe -m unittest discover -s ai-service/tests -v
$env:ONRAASTA_DIAGNOSIS_THREADS = '1'
$env:ONRAASTA_DIAGNOSIS_CONCURRENCY = '1'
$env:ONRAASTA_DIAGNOSIS_VARIANT = 'int8'
& ai-service/.venv/Scripts/python.exe ai-service/tests/benchmark_diagnosis.py
$env:ONRAASTA_DIAGNOSIS_VARIANT = 'fp32'
& ai-service/.venv/Scripts/python.exe ai-service/tests/benchmark_diagnosis.py
```

The Dockerfile uses Python 3.12, one Uvicorn worker and a non-root user. It builds with `ai-service/` as the context. The local-development target excludes models, and the optional NLP bundle target includes only the four verified INT8 files. The runtime contains no training dependencies. Use `/health` for process liveness and monitor `/ready` for text diagnosis. Northflank compatibility remains pending Linux cgroup testing. [Packaging and the constrained verification steps](../docs/AI_OPTIMIZATION_AND_DEPLOYMENT.md)

### Local Windows CPU measurement

Measured with Python 3.11.9, ONNX Runtime 1.22.1, one CPU thread and one prediction at a time.

| Variant | Startup + warm-up | HTTP p50 / p95 | Steady RSS | Windows peak working set |
|---|---:|---:|---:|---:|
| INT8 | 1.01 s | 51.05 / 69.99 ms | 303,112,192 bytes | 351,072,256 bytes |
| FP32 | 1.77 s | 58.69 / 93.34 ms | 851,804,160 bytes | 1,045,405,696 bytes |

With INT8, the held-out Urdu example describing flickering headlights and dash lights produced a top `electrical_fault` score of 0.606016. The API returned `unknown` with that score. The unrelated service receipt request produced an explicit `unknown` prediction at 0.877140.
