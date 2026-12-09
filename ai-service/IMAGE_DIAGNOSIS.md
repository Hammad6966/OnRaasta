# ColCar image diagnosis for local development

OnRaasta runs two externally pretrained ColCar Vision graphs with ONNX Runtime CPU. The image endpoint is opt-in and restricted to direct loopback requests. ColCar’s `beaunix` publisher and Ultralytics are credited for the weights, architecture and tooling. OnRaasta implemented inference and tested the published artifacts. [Pinned model repository](https://huggingface.co/beaunix/colcar-vision/tree/e7339008e63e60891ad7d030735561072439a362)

## Verified graphs

Both file hashes and sizes match Hugging Face revision `e7339008e63e60891ad7d030735561072439a362`. The ONNX checker accepted both models. They use ONNX IR 8 and opset 18, standard ONNX operator domains, and no external weight files. Inputs are FP32 RGB `images [1,3,640,640]`.

| Setting | Tyre | General car damage |
|---|---|---|
| File | `tyres_defect_model.onnx` | `car_defects_model.onnx` |
| Size | 44,753,741 bytes | 89,677,750 bytes |
| SHA-256 | `66add98d8a0aa8e86a09781f86b5f7a0811d654d847fa998d856edb4ffc5bef6` | `8cd9bd96c22491ce5f09b7f5124259e11dd53cf52f8e8665f50d53584578042a` |
| Architecture | YOLOv8s-compatible detection graph | YOLO11m-seg, by graph metadata |
| ONNX output | `output0 [1,10,8400]` | `output0 [1,42,8400]`, `output1 [1,32,160,160]` |
| Classes in ID order | Bulge, Cracks, Flat spots, Good, Pitting, Puncture | crack, dent, glass_shatter, lamp_broken, scratch, tire_flat |

The tyre model card says medium, but the graph has a 32-channel stem, small depth/width, and 11,169,911 FP32 initializer elements, consistent with YOLOv8s. The graph metadata names the export “best” and does not specify a scale. The car graph carries 22,381,944 FP32 initializer elements and identifies itself as YOLO11m-seg. Both differ from the SDS’s YOLOv8n requirement and need supervisor approval. The embedded class IDs take precedence over the card’s list order. [Ultralytics YOLOv8 architecture](https://raw.githubusercontent.com/ultralytics/ultralytics/main/ultralytics/cfg/models/v8/yolov8.yaml)

Images are decoded as JPEG, PNG or WebP, oriented using EXIF, resized with bilinear interpolation, letterboxed with padding value 114, and normalized to FP32 RGB in `[0,1]`. Box centers and extents are decoded separately from the six post-sigmoid class scores. For car damage, the last 32 candidate channels and mask prototypes are segmentation data. OnRaasta returns boxes and does not reconstruct masks. Filtering uses the configured per-model threshold and class-aware NMS at IoU 0.45. The response restores and clips the boxes to the oriented source image.

## License and evaluation scope

The model card and both embedded metadata records designate AGPL-3.0. The local run uses the supplied unmodified artifacts and does not distribute them or provide public access. Before redistribution or remote service use, resolve applicable notices, Corresponding Source and network-use obligations, any Ultralytics terms, and the training data rights chain. The card points to two Roboflow projects advertised as CC BY 4.0. The tyre graph’s training path indicates version 2, while the car graph supplies a local training path. Exact training manifests, original per-image rights and fixture overlap are unverified. This is a blocker for distribution and cloud deployment. [Model card and license](https://huggingface.co/beaunix/colcar-vision) · [Ultralytics licensing](https://www.ultralytics.com/license) · [Tyre dataset](https://universe.roboflow.com/landebeau7/tyre-defect-detection-ewz6t) · [Car damage dataset](https://universe.roboflow.com/landebeau7/car-damage-type-detection-end-game-ranzq)

## Local setup

Install the service requirements, which include Pillow alongside the existing ONNX Runtime and NumPy. No PyTorch or Ultralytics runtime is needed. From the repository root in PowerShell:

```powershell
$env:ONRAASTA_IMAGE_MODEL_DIR = (Resolve-Path 'ml-training/image-model/colcar').Path
$env:ONRAASTA_IMAGE_MODELS = 'tyre'
python -m uvicorn main:app --app-dir ai-service --host 127.0.0.1 --port 8000 --workers 1 --no-proxy-headers
```

| Environment variable | Default |
|---|---|
| `ONRAASTA_IMAGE_MODELS` | Empty and disabled. Opt in with `tyre`, `car`, or `tyre,car` |
| `ONRAASTA_IMAGE_MODEL_DIR` | `ai-service/model-artifacts/colcar` |
| `ONRAASTA_IMAGE_TYRE_PATH`, `ONRAASTA_IMAGE_CAR_PATH` | The respective verified filename inside the model directory |
| `ONRAASTA_IMAGE_TYRE_CONFIDENCE`, `ONRAASTA_IMAGE_CAR_CONFIDENCE` | `0.50`, configurable from `0.25` to `1.0` |
| `ONRAASTA_IMAGE_THREADS` | `1`, configurable from 1–8 |

Each selected graph loads once. A missing or rejected graph stays unavailable and other configured graphs remain usable. One image upload/inference request can be active. Image inference shares the text service’s inference slots, which default to one. Keep a single Uvicorn worker and one CPU thread per model for local development. Use only the detector needed for a test. The model binaries are excluded from the Git and Docker contexts.

`GET /diagnose/image/status` returns availability and loaded detectors. `POST /diagnose/image` takes up to three multipart `images` fields, at most 5 MiB per photo, with a bounded request body and a 16-megapixel cap. It keeps `detections` and `combined_fault_class` and adds verified model source, model name and zero-based image index. Boxes are `[x1,y1,x2,y2]` in pixels. A missing model, a busy worker, and inference failures yield HTTP 503. Oversized bodies or files yield HTTP 413 and invalid images yield HTTP 422.

Flutter uses the existing debug `ONRAASTA_AI_URL` define. For an emulator, `adb reverse tcp:8000 tcp:8000` with `ONRAASTA_AI_URL=http://127.0.0.1:8000` is the direct loopback path. Select up to three gallery photos and tap **Analyze photos**. Only the car model’s explicit `tire_flat` result offers a driver-confirmable `flat_tire` suggestion. Tyre `Flat spots` and `Puncture` have different meanings and never set a breakdown class. Cosmetic and tyre findings are visual observations. The service does not retain or attach photos to the job. The driver can confirm the suggestion, use manual fault selection, confirm a text suggestion, or submit the description alone. A result cannot establish roadworthiness.

## Benchmark method

The [six Prompt 9 fixtures](../ml-training/image-model/fixtures.tsv) provide sample behaviour only. There are no independent bounding-box annotations for measuring mAP. The Windows benchmark uses in-process multipart FastAPI requests at the 0.50 threshold, with one CPU thread and 24 timed single-photo requests per configuration in fresh processes. Combined runs interleave real DistilBERT INT8 requests while the selected image models are resident. Network time is excluded. Peak numbers are Windows process working sets; they are not Linux cgroup measurements.

```powershell
$env:PYTHONPATH = 'ai-service'
python ai-service/tests/benchmark_colcar.py --models tyre
python ai-service/tests/benchmark_colcar.py --models car
python ai-service/tests/benchmark_colcar.py --models tyre --nlp
python ai-service/tests/benchmark_colcar.py --models tyre,car --nlp
```

The benchmark requires local test-only `httpx==0.27.2` and `psutil==7.0.0`. No cloud resource capacity is assumed. Verify Linux cgroup peak memory, startup and realistic workloads in isolation after resolving rights and SDS approval.

| Loaded models | API startup (ms) | Image p50 / p95 (ms) | Steady RSS (bytes) | Peak working set (bytes) |
|---|---:|---:|---:|---:|
| Tyre | 545 | 1,209 / 1,424 | 230,072,320 | 251,539,456 |
| Car | 909 | 4,677 / 5,741 | 582,303,744 | 608,493,568 |
| Tyre + DistilBERT INT8 | 1,841 | 1,224 / 1,421 | 445,894,656 | 466,751,488 |
| Tyre + car + DistilBERT INT8 | 3,346 | 5,758 / 7,332 | 929,021,952 | 948,834,304 |

Development tests overlapped some benchmark runs, so treat latency as a local observation. Keep image inference disabled on the hosted service. For a local flat-tyre demo, enable only `car` alongside the existing text service. Enabling both image graphs incurs the measured combined footprint, while tyre-only gave no useful detection on this particular pilot set.

### Observed photo results at the default threshold

| Fixture | Tyre model | Car model |
|---|---|---|
| Flat tyre | No detection | `tire_flat` 0.90678, box `[0.9, 1.4, 946.2, 720.0]`; API suggestion `flat_tire` |
| Damaged front end | No detection | `lamp_broken` 0.86851 and `dent` 0.82166; API `unknown` |
| Shattered rear glass | No detection | No detection |
| Apparently undamaged car | No detection | No detection |
| Unrelated brick wall | False `Good` 0.62212; API `unknown` | No detection |
| Rainy night | No detection | No detection |

The front-end fixture description identifies a dirty headlight, so the `lamp_broken` prediction is unverified. The tyre model missed the flat tyre and gave a false detection on a brick wall. `Good` never produces a fault suggestion or a roadworthiness signal. The sample set is too small for estimates of accuracy, recall or false-positive rate. These observations support a local demonstration only.

The later INT8 allocator comparison used the same ColCar graphs, shapes, thresholds and decoder. Image inference remains opt-in and loopback-only. See the [combined resource measurements and candidate decision](../docs/AI_OPTIMIZATION_AND_DEPLOYMENT.md#local-windows-measurements).

### Focused verification

```powershell
$env:PYTHONPATH = 'ai-service'
$env:ONRAASTA_TEST_REAL_IMAGES = '1'
$env:ONRAASTA_TEST_REAL_MODELS = '1'
python -m unittest discover -s ai-service/tests -q
# Run these from mobile/
flutter test --no-pub test/breakdown_handoff_test.dart --reporter expanded
flutter analyze --no-pub --no-fatal-infos lib/features/user/report_breakdown_screen.dart lib/services/ai_service.dart test/breakdown_handoff_test.dart
```

The 33 API tests passed, covering pinned model loading and real inference, multipart uploads, corrupt and oversized inputs, no detection, missing model files, local access restrictions, and NLP and recommendation regressions. The 28 Flutter tests passed, including explicit photo confirmation, stale confirmation clearing and manual fallback. Dart analysis reported zero errors, zero warnings and three existing style infos.
