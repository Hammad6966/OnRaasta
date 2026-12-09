# AI optimization and deployment

## Target and release recommendation

The confirmed Northflank service is `onraasta-ai` on the Free `nf-compute-20` plan, with 512 MB RAM, 0.2 shared vCPU and one instance. Use approximately 400 MB peak container memory as the engineering target. Docker and Podman were unavailable on the Windows workstation, and WSL reported no installed Linux distribution. All new measurements below are local process measurements. Linux cgroup memory, throttled latency, cold starts and Northflank compatibility remain unverified.

| Workload | Recommendation |
|---|---|
| NLP | INT8 only, provisional and pending constrained Linux verification. Keep FP32 as an offline reference. Production diagnostic approval also requires independent quality review. |
| Image | Keep disabled on Northflank. ColCar remains opt-in and loopback-only. Find a rights-cleared, compact detector with a genuine flat/damaged tyre class before reconsidering deployment. |
| Combined | Run text, cost estimates and ranking on the hosted service. Leave image inference off. Existing joint image configurations have insufficient headroom, lack Linux validation and carry unresolved licensing issues. |

## Text runtime and model inventory

The CPU service loads and warms one tokenizer and one selected graph per process. It uses the training-compatible cased tokenizer, up to 128 tokens, the original 12 labels and softmax, and rejects a top `unknown` or a known score below **0.65**. INT8 uses the `low-memory` profile by default. It disables the ONNX Runtime CPU arena and memory patterns, retaining full graph optimization and weight prepacking. FP32 defaults to the previous allocator settings in the `reference` profile. The same reference profile can be used with INT8 for an A/B comparison. One ONNX intra-op thread, one inter-op thread, sequential execution and disabled spinning limit CPU use. The Docker service disables tokenizer parallelism and runs one non-root Uvicorn worker. [ONNX Runtime threading](https://onnxruntime.ai/docs/performance/tune-performance/threading.html) · [Graph optimizations](https://onnxruntime.ai/docs/performance/graph-optimizations/)

Text and opt-in local image diagnosis share bounded inference slots. An overlapping request gets HTTP 503 with `Retry-After: 1` when the slot is busy. On cancellation, the slot stays occupied until native inference returns. Estimates and ranking are independent of model readiness. Node continues to authenticate the Driver, limit AI requests and forward text/estimate/rank calls with `INTERNAL_API_KEY`. Mobile keeps manual fault selection and requires confirmation before a known suggestion is applied. [AI boundary](location-privacy-and-ai-boundary.md)

| File | Bytes | Role |
|---|---:|---|
| `model.int8.onnx` | 135,757,395 | Hosted candidate |
| `model.onnx` | 541,466,546 | Offline reference |
| `tokenizer.json` | 2,919,460 | Shared tokenizer |
| `labels.json` | 577 | Shared ordered label map |
| `metadata.json` | 4,854 | Shared training metadata |

The original `onraasta-fault-model.zip` has SHA-256 `2805cc0055f50c54d5af6477dd82272d8ad1d1082bd09f959d51db08a80ca2fe`. Existing extracted files matched the archive members. The [checked-in artifact manifest](../ai-service/data/diagnosis_artifacts.json) records sizes and SHA-256 values. Startup streams verification of the selected graph and its three support files before loading ONNX. An absent or mismatched file leaves `/ready` and valid text requests at 503, with `/health`, estimates and recommendation still available. Use a trusted read-only release directory and restart for approved artifact revisions.

## Local Windows measurements

Python 3.11.9 and ONNX Runtime 1.22.1, one thread and one inference slot. These are fresh FastAPI TestClient processes with 120 short requests, 12 requests truncated to 128 tokens, and a burst of eight long requests. Startup includes lifespan setup. Model initialization includes hashing, session creation, tokenizer loading and one warm-up inference. Memory is Windows process working set, in decimal MB. Historical FP32 peak was 1,045 MB.

| Measure | INT8 reference allocator | INT8 low-memory allocator |
|---|---:|---:|
| App startup / model initialization | 1,020 / 982 ms | 1,069 / 1,028 ms |
| Ready idle working set | 305.35 MB | 257.88 MB |
| Working set after repeated requests and burst | 306.76 MB | 255.07 MB |
| Peak working set | 348.68 MB | 345.84 MB |
| Short request p50 / p95 | 46.82 / 63.78 ms | 47.11 / 67.32 ms |
| 128-token request p50 / p95 | 232.26 / 291.84 ms | 257.42 / 319.06 ms |
| Eight-request burst and next request | 1 success, 7 busy, then 200 | 1 success, 7 busy, then 200 |

The low-memory profile saved 51.68 MB after repeated requests and 2.84 MB at peak in this comparison. Reference working set grew 1.08 MB from initial warm-up to the final request. Low-memory fell 3.57 MB over that interval. No requests timed out or ran out of memory during these short Windows runs. Long-running memory behavior and latency under 0.2 vCPU are pending. Turning off prepacking saved under 0.5 MB of steady memory in the preliminary direct ONNX probe and increased median latency from 24.75 to 30.67 ms. Reducing graph optimization to `ORT_ENABLE_EXTENDED` produced no meaningful steady memory reduction in that probe. Both settings were kept. Further quantization was deferred because the existing INT8 export meets the local memory target and already has material quality trade-offs.

| Image configuration | Startup | Image p50 / p95 | Windows peak working set |
|---|---:|---:|---:|
| Tyre only, historical | 545 ms | 1,209 / 1,424 ms | 251.54 MB |
| Car only, historical | 909 ms | 4,677 / 5,741 ms | 608.49 MB |
| Tyre + prior INT8, historical | 1,841 ms | 1,224 / 1,421 ms | 466.75 MB |
| Tyre + low-memory INT8, 12 timed images | 1,179 ms | 669 / 769 ms | 415.16 MB |
| Both + prior INT8, historical | 3,346 ms | 5,758 / 7,332 ms | 948.83 MB |
| Both + low-memory INT8, 8 timed images | 1,663 ms | 3,282 / 3,488 ms | 894.60 MB |

Image runs interleaved real text requests with the existing six photo fixtures. The runs use different sample counts and workstation load, so historical latency provides context only. In the new tests the tyre model again missed the flat tyre and returned `Good` at 0.62212 on the brick wall. The car model returned `tire_flat` at 0.90678 with box `[0.9, 1.4, 946.2, 720.0]`. On the damaged front, it detected `lamp_broken` at 0.86851 and `dent` at 0.82166. See the [fixture provenance and caveats](../ai-service/IMAGE_DIAGNOSIS.md). This small fixture set does not establish detector accuracy.

## Quality and image model decision

The 600-row held-out set is synthetic, as are the training corpus and separate 56-row challenge set. The original FP32 and INT8 test macro F1 scores were 76.54% and 71.25%, respectively. INT8 accepted 59.50% of held-out rows at 0.65 versus 76.33% for FP32. Against the original PyTorch reference, INT8 had 91.35% raw label parity and 78.85% acceptance-policy parity on 104 samples. Both variants had zero suspension recall. Brake failure recall was 60% INT8 and 94% FP32, and INT8 fuel recall was 38%. Softmax scores are uncalibrated. Independent automotive and bilingual review remains pending. Start with rights-cleared, independently labeled examples in English, Urdu, Roman Urdu and mixed input, with enough suspension, brakes, fuel and out-of-domain cases for per-class evaluation. Targeted data collection and training are justified if failures persist there. Keep the current weights and threshold fixed for this verification. [Original evaluation](../ai-service/README.md#measured-kaggle-results)

The two Windows INT8 allocator profiles produced identical scores for all 12 classes across the same 600 test and 56 challenge rows. The raw label and 0.65 policy decisions agreed on all 656 rows, and the maximum absolute softmax delta was zero. With production-style batch-one processing, raw test accuracy was 72.00%, macro F1 was 69.26%, and 344 of 600 passed the confidence policy, with 276 correct among those accepted. Challenge raw accuracy was 75.00%, with 28 correct of 33 accepted and 10 of 12 negatives rejected. Batch-one test recall was 0% suspension, 48% brakes and 42% fuel. The split hashes match the artifact metadata. Using the original training evaluator's batch-16 CPU adapter on the same Windows machine changed 53 test raw labels and 65 policy decisions relative to batch-one, giving 73.67% raw test accuracy, 71.06% macro F1 and 59.17% coverage. Kaggle's batch-16 figures were 73.83%, 71.25% and 59.50%. The test supports batch-dependent results, with a small difference from Kaggle still unassigned. Keep batch-one inference for API compatibility and use the production batch size and CPU runtime when evaluating a future release.

Sample authenticated low-memory API responses were English `flat_tire` 0.91300, Urdu `fuel_problem` 0.92306, Roman Urdu `brake_failure` 0.94194, mixed `dead_battery` 0.79952, unrelated `unknown` 0.87714 and ambiguous `unknown` 0.80112.

## Focused verification and reproduction

Use the existing verification Python environment with the service dependencies, HTTPX and psutil. From the workspace root in PowerShell:

```powershell
$env:PYTHONPATH='ai-service;ai-service/tests'
$env:ONRAASTA_TEST_REAL_MODELS='1'
$env:ONRAASTA_TEST_REAL_IMAGES='1'
python -m unittest -v test_runtime test_internal_access test_estimate test_recommend test_image_diagnosis
python ai-service/model_artifacts.py ai-service/model-artifacts --variant int8
python ai-service/model_artifacts.py ai-service/model-artifacts --variant fp32
$env:INTERNAL_API_KEY='test-only-local-benchmark-key-000000'
$env:ONRAASTA_DIAGNOSIS_PROFILE='reference'
python ai-service/tests/benchmark_diagnosis.py --iterations 120 --held-out ml-training/data/draft/test.jsonl ml-training/data/draft/challenge.jsonl --predictions .task-temp/nf-reference.json
$env:ONRAASTA_DIAGNOSIS_PROFILE='low-memory'
python ai-service/tests/benchmark_diagnosis.py --iterations 120 --held-out ml-training/data/draft/test.jsonl ml-training/data/draft/challenge.jsonl --predictions .task-temp/nf-low-memory.json
python ai-service/tests/benchmark_colcar.py --models tyre --nlp --iterations 12
python ai-service/tests/benchmark_colcar.py --models tyre,car --nlp --iterations 8
```

The five Python test modules passed **38/38** with actual FP32, INT8 and ColCar artifacts, including corrupt/missing files, authentication, unchanged contracts, low confidence and cancellation. Both variant manifests passed. A separate process with image-only imports blocked passed liveness and INT8 readiness. The Node check below passed **28/28**, including a real authenticated local diagnosis (`flat_tire` 0.84717), estimate and ranking. The first sandboxed Node attempt returned `spawn EPERM` before the test bodies ran. The loopback-enabled rerun passed.

```powershell
# From backend/, with the verification Python on PATH
$env:ONRAASTA_TEST_AI_HTTP='true'
$env:ONRAASTA_TEST_REAL_MODELS='1'
node --test test/ai-proxy.test.js test/recommendation.test.js
```

| Image graph | Bytes | Verified export and coverage |
|---|---:|---|
| `tyres_defect_model.onnx` | 44,753,741 | YOLOv8s-compatible detector. Bulge, Cracks, Flat spots, Good, Pitting and Puncture. |
| `car_defects_model.onnx` | 89,677,750 | YOLO11m-seg, used for boxes. Crack, dent, glass_shatter, lamp_broken, scratch and tire_flat. |

Both ColCar graphs require fixed `[1, 3, 640, 640]` inputs. Smaller images still have to be letterboxed to 640. An actual reduction requires a supported re-export and a separate parity and quality evaluation. INT8 vision conversion might lower arithmetic or weight costs but requires a compatible graph, suitably licensed calibration/evaluation data and memory measurement. Lazy loading or unloading changes the time of allocation and adds cold-start work. Separate processes share the same cgroup limit and can duplicate runtime memory. On-device ONNX could isolate cloud resource demand, subject to rights clearance, mobile integration and physical-device validation.

The tyre model missed the flat-tyre fixture and returned `Good` on an unrelated brick wall. The car model detected the flat tyre but exceeded 512 MB even without NLP in the reference Windows benchmark. Both ColCar exports declare AGPL-3.0; the upstream training project cites data licenses but the full provenance and rights chain is unresolved. Neither graph meets the SDS YOLOv8n design. The earlier artemxdata YOLOv8n candidate includes a tyre-flat label and is smaller, but its repository's source terms do not resolve checkpoint redistribution or CarDD restrictions. A newer automotive segmentation card with a `tire flat` class uses Ultralytics YOLO26 and its Apache-2.0 badge does not establish its complete upstream rights or a measured lightweight export. Generic vehicle detectors identify vehicles or parts, with no verified fault mapping. No suitable rights-cleared replacement was established. The next image task is to shortlist one compact candidate with confirmed weight, data and deployment terms and test flat/damaged tyres, cosmetic damage and hard negatives. Fine-tune a compact model only if that search or the independent evaluation rules out direct reuse. [ColCar model card at the pinned revision](https://huggingface.co/beaunix/colcar-vision/tree/e7339008e63e60891ad7d030735561072439a362) · [Ultralytics terms](https://www.ultralytics.com/license) · [Earlier YOLOv8n candidate](https://github.com/artemxdata/Car-Damage-Assessment-AI) · [CarDD license](https://cardd-ustc.github.io/docs/CarDD_license.pdf) · [YOLO26 candidate card](https://huggingface.co/Danishali273/Car-Damage-Type-Segmentation)

## Packaging and proposed environment

The Docker `runtime` and `nlp-bundle` targets install the minimal CPU inference requirements with ONNX Runtime and Tokenizers. The default `local-development` target adds the existing image dependencies. The general Docker context excludes local model files and credentials. The bundle target copies only the verified INT8 graph and its three companion files from an explicit build context. Build and runtime both verify the files. There is no startup download or reliance on mutable container-local storage for persistency. The deployment image contains the NLP model only. Confirm the Northflank ingress and service-to-service TLS before release. Store `INTERNAL_API_KEY` in runtime secrets for both Node and the AI service and keep it out of Git, image layers, build arguments and logs. Use `/health` as liveness and monitor `/ready` as text diagnosis readiness. [Northflank Docker builds](https://northflank.com/docs/v1/application/build/build-with-a-dockerfile) · [Northflank secret injection](https://northflank.com/docs/v1/application/secure/inject-secrets)

| Setting | Proposed value |
|---|---|
| `ONRAASTA_DIAGNOSIS_MODEL_DIR` | `/opt/onraasta/model` |
| `ONRAASTA_DIAGNOSIS_VARIANT` | `int8` |
| `ONRAASTA_DIAGNOSIS_PROFILE` | `low-memory` |
| `ONRAASTA_DIAGNOSIS_THREADS`, `ONRAASTA_DIAGNOSIS_CONCURRENCY` | `1` each |
| `TOKENIZERS_PARALLELISM` | `false` |
| `ONRAASTA_IMAGE_MODELS` | empty |
| `INTERNAL_API_KEY` | Matching secret in Node and FastAPI |
| Node `AI_SERVICE_URL` | Authorized AI HTTPS upstream in hosted mode |

Preferred handoff after approval is an immutable NLP-only container image referenced by digest, imported from an already approved registry if the existing free storage and transfer quota allows it. A versioned GitHub Release asset is an alternative for the team's own cleared NLP bundle outside Git history. Its size is within the per-file release asset limit. Acquire such an asset in a controlled build or artifact staging step, then verify the ZIP and extracted files against the trusted release manifest. A pre-provisioned read-only mount is suitable for local verification and should be used on the host only if existing free durable provisioning is confirmed. The pinned DistilBERT base card lists Apache-2.0, and the OnRaasta dataset manifest lists CC0-1.0 for the synthetic data. Preserve applicable notices and confirm the team's right to publish its fine-tuned export before external distribution. Keep the ColCar weights, third-party candidate weights and photo fixtures outside all release artifacts. No registry, upload or release was created. [DistilBERT base at the training revision](https://huggingface.co/distilbert/distilbert-base-multilingual-cased/tree/45c032ab32cc946ad88a166f7cb282f58c753c2e) · [GitHub Release asset limits](https://docs.github.com/en/repositories/releasing-projects-on-github/about-releases#storage-and-bandwidth-quotas) · [Northflank registry imports](https://northflank.com/docs/v1/application/build/import-container-images)

## Reproduce the constrained Linux gate

From the repository root on a machine with Docker BuildKit and a cgroup v2 Linux backend, build from the existing local ZIP. These instructions are for an isolated local test and use an expendable local key.

```bash
python ai-service/extract_diagnosis_model.py ml-training/artifacts/onraasta-fault-model.zip --variant int8 --output .task-temp/nlp-bundle
python ai-service/model_artifacts.py .task-temp/nlp-bundle --variant int8
docker buildx build --load --target nlp-bundle --build-context nlp_artifact=.task-temp/nlp-bundle \
  -t onraasta-ai:nlp-local ai-service
export INTERNAL_API_KEY="$(python -c 'import secrets; print(secrets.token_hex(32))')"
docker run -d --name onraasta-ai-nlp-check --memory=512m --memory-swap=512m --cpus=0.2 \
  --env INTERNAL_API_KEY -p 127.0.0.1:8000:8000 onraasta-ai:nlp-local
curl -fsS http://127.0.0.1:8000/health
curl -fsS http://127.0.0.1:8000/ready
curl -fsS -H "X-Internal-API-Key: $INTERNAL_API_KEY" -H 'Content-Type: application/json' \
  --data '{"text":"The front tyre lost all air after hitting a nail."}' http://127.0.0.1:8000/diagnose/text
docker logs --timestamps onraasta-ai-nlp-check
docker exec onraasta-ai-nlp-check sh -c 'cat /sys/fs/cgroup/memory.current /sys/fs/cgroup/memory.peak /sys/fs/cgroup/memory.events /sys/fs/cgroup/cpu.max /sys/fs/cgroup/cpu.stat'
docker inspect --format '{{.State.OOMKilled}} {{.State.ExitCode}}' onraasta-ai-nlp-check
```

Poll readiness during startup and record elapsed time from `docker run`. Repeat the same short and 128-token workload, then send an eight-request burst and verify successful recovery after any 503. Record cgroup memory at boot, idle and after each repeated wave, cumulative `memory.peak`, `oom`/`oom_kill`, CPU throttling and latency with the 8-second Node text timeout in mind. Docker's `512m` is 536,870,912 bytes. Also test 512,000,000 bytes if provider accounting is unclear. Require no OOM/restarts, peak memory near or under 400 MB and stable repeat behavior before treating the service as technically suitable. Verify p95 against the SDS 500 ms target separately and keep the recorded hosting deviation explicit. ColCar is excluded from the deployment image. Additional combined evaluation belongs in an isolated local environment once a candidate's rights and shape are verified.
