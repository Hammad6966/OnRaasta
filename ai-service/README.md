# OnRaasta text diagnosis

See [ColCar image diagnosis](IMAGE_DIAGNOSIS.md) for the separate local-development photo workflow.

The FastAPI service runs the fine-tuned multilingual DistilBERT export on the ONNX Runtime CPU provider. It loads one tokenizer and one selected model per process, then checks them with a startup inference. The export uses the original cased tokenizer, special tokens, and a 128-token limit. The service trims outer whitespace and preserves language, spelling and casing.

`POST /diagnose/text` accepts `{"text":"..."}` and returns the existing `fault_class`, `confidence`, `cost_range`, and `skill_required` fields. Confidence is the top softmax score. Explicit `unknown` predictions and known predictions below 0.65 return `unknown` with the existing generic cost and skill mapping. A rejected score is still the top model score, which may correspond to a rejected known class. Flutter displays “Could not determine” and offers manual selection. A known suggestion is attached to a job only after the user confirms it. A manually selected category is stored in the optional `faultClass` field and used for mechanic skill matching without an AI score or estimate. The description-only path remains available.

## Local startup

From the repository root in PowerShell with Python 3.11 or 3.12:

```powershell
python ai-service/extract_diagnosis_model.py ml-training/artifacts/onraasta-fault-model.zip
python -m venv ai-service/.venv
& ai-service/.venv/Scripts/python.exe -m pip install -r ai-service/requirements.txt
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
| `ONRAASTA_DIAGNOSIS_THREADS` | `1` | ONNX intra-op threads, 1–16 |
| `ONRAASTA_DIAGNOSIS_CONCURRENCY` | `1` | Maximum simultaneous predictions per process, 1–8 |

Restart the service after changing settings or replacing artifacts. Saturation returns HTTP 503 with `Retry-After: 1`; requests do not queue for inference. Missing or invalid model files and inference failures return HTTP 503 for valid diagnosis input. A malformed, blank or over-2,000-character description returns HTTP 422. Bodies above 32 KiB return HTTP 413. `GET /health` checks process liveness and remains HTTP 200 without a model. `GET /ready` reports whether the selected model passed startup loading and warm-up, returning HTTP 503 when unavailable. Recommendation requests remain independent of model availability.

```powershell
Invoke-RestMethod http://127.0.0.1:8000/ready
Invoke-RestMethod http://127.0.0.1:8000/diagnose/text -Method Post -ContentType 'application/json' -Body '{"text":"The air pressure is gone from my front tyre after I drove over a nail."}'
```

Point Flutter's existing `ONRAASTA_AI_URL` compile-time define at the locally reachable AI address if testing the app. Keep `ONRAASTA_SERVER_URL` pointed at the corresponding Node backend, which accepts the optional manual category. Point Node's existing `AI_SERVICE_URL` at the AI service for recommendation ranking.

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

To run the focused API and local measurement suite from the repository root, install `httpx==0.27.2` and `psutil==7.0.0` into the local verification environment in addition to the service requirements. Benchmark runs are separate fresh processes with 100 warmed, sequential, batch-one in-process HTTP requests. Their latency includes FastAPI routing and serialization.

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

The opt-in Dockerfile uses Python 3.12, one Uvicorn worker and a non-root user. Build with `ai-service/` as the Docker context. The build excludes models and training dependencies. For eventual use on the existing Northflank service, provide the reviewed model package through an approved read-only artifact path readable by the runtime user and set `ONRAASTA_DIAGNOSIS_MODEL_DIR` accordingly. Keep one worker and start with one inference and one CPU thread. Check cold start, peak memory including startup, CPU, request limits and restarts against the existing free allocation before changing the live service. Use `/health` for process liveness and monitor `/ready` for text diagnosis. Coordinate Node and Flutter releases for the additive manual-category field. The container and Northflank configuration have not been deployed or verified against the hosted budget. [ONNX Runtime thread settings](https://onnxruntime.ai/docs/performance/tune-performance/threading.html)

### Local Windows CPU measurement

Measured with Python 3.11.9, ONNX Runtime 1.22.1, one CPU thread and one prediction at a time.

| Variant | Startup + warm-up | HTTP p50 / p95 | Steady RSS | Windows peak working set |
|---|---:|---:|---:|---:|
| INT8 | 1.01 s | 51.05 / 69.99 ms | 303,112,192 bytes | 351,072,256 bytes |
| FP32 | 1.77 s | 58.69 / 93.34 ms | 851,804,160 bytes | 1,045,405,696 bytes |

With INT8, the held-out Urdu example describing flickering headlights and dash lights produced a top `electrical_fault` score of 0.606016. The API returned `unknown` with that score. The unrelated service receipt request produced an explicit `unknown` prediction at 0.877140.
