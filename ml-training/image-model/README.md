# OnRaasta automotive image model evaluation

**Decision C: reject this checkpoint for integration or fine-tuning until the rights chain is established.** The pinned files support a genuine compact ten-class visual detector. The training dataset terms are unresolved and the checkpoint needs a disposable execution boundary. The current OnRaasta image mock and DistilBERT service remain as before.

## Provenance and actual checkpoint metadata

The original training and weights are by Artem (`@artemxdata`). OnRaasta matched the local files to the source and audited the checkpoint ZIP without unpickling it. GitHub reports the model was introduced in `e533ab2a8f2d43b58850b11ee7bdd9565aeefe71`. The inspected repository snapshot is `e4879d4fa6736e89bb22572cd8993d7bd56416c7`. Both local Git blob hashes match the pinned GitHub Contents metadata. GitHub reported zero releases. [Repository snapshot](https://github.com/artemxdata/Car-Damage-Assessment-AI/tree/e4879d4fa6736e89bb22572cd8993d7bd56416c7) · [Pinned model directory](https://github.com/artemxdata/Car-Damage-Assessment-AI/tree/e4879d4fa6736e89bb22572cd8993d7bd56416c7/models)

| File | Bytes | Git blob SHA-1 | Local SHA-256 |
|---|---:|---|---|
| `best.pt` | 6,234,410 | `5271ba10c943ca721f4706ff0c4d5216cb6dfbe1` | `f1cff663ce47e1ac615da6f7a9b034a5ebbf7bedf75cf38f34d2c85fc6b761ce` |
| `training_config.json` | 395 | `cab8f1fa1d2e457bb72c6c9eb0b39622c711934d` | `6f8127c921af5065422e958e3df5be8ddace8f0e85b718ce82dc8a7ebca9c424` |

Static inspection found an Ultralytics `DetectionModel` with a `Detect` head, `yolov8n.pt` as base, depth 0.33, width 0.25, three input channels, and ten classes. Training metadata says **640 × 640**, 50 epochs, batch 16, Ultralytics 8.4.51. The notebook requests Roboflow workspace `cardd-diezp`, project `detection-m16cd`, version **1**. The exported runtime signature and parameter count require a real isolated run. [Pinned training notebook](https://raw.githubusercontent.com/artemxdata/Car-Damage-Assessment-AI/e4879d4fa6736e89bb22572cd8993d7bd56416c7/notebooks/train_yolov8_cardd.ipynb)

| Author-reported measure | Companion JSON | Embedded checkpoint |
|---|---:|---:|
| mAP50 | 58.09% | 58.086% |
| mAP50–95 | 40.93% | 40.932% |
| Precision | 67.49% | 67.482% |
| Recall | 53.44% | 53.223% |

The artifacts disagree slightly on recall. Neither column is an OnRaasta measurement. [Pinned training configuration](https://raw.githubusercontent.com/artemxdata/Car-Damage-Assessment-AI/e4879d4fa6736e89bb22572cd8993d7bd56416c7/models/training_config.json)

## Licensing and dataset discrepancies

- The upstream repository ships an MIT license notice. The checkpoint independently embeds **AGPL-3.0**, and Ultralytics documents AGPL-3.0 and Enterprise terms for its software and models. The MIT notice alone does not establish a license for this checkpoint or derivatives. Conversion to ONNX does not resolve licensing. Confirm the specific weights grant, attribution, distribution and hosted-use obligations before any integration. [Repository LICENSE](https://github.com/artemxdata/Car-Damage-Assessment-AI/blob/main/LICENSE) · [Ultralytics licensing](https://www.ultralytics.com/license)
- The exact Roboflow export advertises **CC BY 4.0** and 10,000 images. The official CarDD project describes approximately 4,000 images and six classes, and its agreement requires prior consent for research, separate authorization for commercial use, and permission before transferring the data. The relationship between those versions, the source of the additional labels/images, and the uploader’s authority to grant CC BY 4.0 were not established. That is a redistribution and deployment blocker. No CarDD data was downloaded. [Roboflow v1](https://universe.roboflow.com/cardd-diezp/detection-m16cd/dataset/1) · [Official CarDD project](https://cardd-ustc.github.io/) · [Official dataset agreement](https://cardd-ustc.github.io/docs/CarDD_license.pdf)

## OnRaasta class coverage

| ID | Checkpoint class | Use for roadside reports |
|---:|---|---|
| 0 | `crack` | Generic visible damage. Location and significance require review. |
| 1 | `crash` | Collision-related damage signal. |
| 2 | `dent` | Generally bodywork/cosmetic. |
| 3 | `dislocated part` | Visible displaced part. Severity needs review. |
| 4 | `glass shatter` | Visible glass damage, potentially relevant to visibility. |
| 5 | `lamp broken` | Visible lamp damage. Does not identify an electrical fault or lamp function. |
| 6 | `no part` | Visible missing part. The label does not identify the part or cause. |
| 7 | `rub` | Generally cosmetic surface damage. |
| 8 | `scratch` | Generally cosmetic surface damage. |
| 9 | `tire flat` | Direct visual candidate for OnRaasta’s `flat_tire` suggestion. |

The SDS file was unavailable in this workspace, so the comparison uses the implemented diagnosis taxonomy and the existing mock’s image box/class output. `tire flat` is the only direct match to the known OnRaasta breakdown classes. There is no dedicated generic tyre-damage class. An image alone does not establish a battery, overheating, oil or coolant leak, brake, transmission, fuel, AC, electrical, or suspension diagnosis. An empty detection list cannot establish roadworthiness. [Existing image route](../../ai-service/routers/diagnose.py)

## Independent evaluation design

[fixtures.tsv](fixtures.tsv) records six Commons candidates spanning a flat tyre, body damage, shattered glass, an apparently undamaged visible car area, an unrelated image, and night glare. Its titles resolve as Wikimedia Commons file pages and include author, license and capture date. The post-2023 captures are later than the reported Roboflow v1 export. The 2010 broken-glass photo could overlap training and belongs only in a descriptive demo unless deduplicated. The exact upstream training image inventory was unavailable. For a scored set, prefer new, consented, post-checkpoint photographs, with multiple vehicles, cameras and lighting conditions. Add punctures, sidewall damage and broken lamps. Annotate visible boxes independently of detections, include reviewed negatives, and group by vehicle, scene and source so crops and similar photographs stay together. Compare exact and perceptual hashes against the upstream inventory if permission and access become available.

All six Commons previews were downloaded after temporary HTTP 429 responses. All six decoded and produced a `[1,3,640,640]` input tensor in the local preprocessing check. The exact preview hashes are in the fixture table. No independent photographs were run through the model, so there are no detections, false-positive counts, precision, recall, mAP, or parity measurements to report. Where photos are available, the evaluator reports per-image detections and counts on declared negatives. With independent COCO annotations it also calculates per-class AP50/AP50–95, COCO mAP50/mAP50–95, and precision and recall at confidence 0.25 and IoU 0.50.

## Restricted workflow

PyTorch static inspection found globals for the full serialized detection model, so the checkpoint cannot be treated as a plain tensor dictionary. No matching upstream ONNX release was found. This host had no Docker or Podman command, no Windows Sandbox executable and no installed WSL distributions. The Codex workspace can read unrelated files, so it was not used to deserialize the checkpoint. The export runner uses the verified input hashes, an explicit class allowlist, `map_location="cpu"`, and `weights_only=True` inside a separate offline container. Treat any rejected type as a blocker and request an independently verified tensor-only or ONNX export. Keep checkpoint security protections enabled. [PyTorch serialization safety](https://docs.pytorch.org/docs/2.10/notes/serialization.html)

After rights and isolation are cleared, prepare the candidate previews and a disposable Linux VM or Docker environment with no credentials. Build dependencies before exposing the checkpoint. The build context copies scripts only. Runtime receives two specific read-only files, the read-only fixture directory and a fresh writable output directory. Give the non-root UID 65532 write access only to that output directory.

```powershell
python ml-training/image-model/fetch_fixtures.py
$modelRoot = (Resolve-Path ml-training/image-model).Path
$output = (New-Item -ItemType Directory (Join-Path $modelRoot 'results')).FullName
docker build -t onraasta-image-eval $modelRoot
docker run --rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges --memory 3g --cpus 1 --pids-limit 64 `
  --tmpfs /tmp:rw,noexec,nosuid,nodev,mode=1777,size=256m `
  --mount "type=bind,source=$modelRoot\best.pt,target=/inputs/best.pt,readonly" `
  --mount "type=bind,source=$modelRoot\training_config.json,target=/inputs/training_config.json,readonly" `
  --mount "type=bind,source=$modelRoot\fixtures,target=/fixtures,readonly" `
  --mount "type=bind,source=$output,target=/results" `
  onraasta-image-eval sh -c 'python export_isolated.py --checkpoint /inputs/best.pt --config /inputs/training_config.json --output /results/run /fixtures/*.jpg /fixtures/*.png'
```

The expected ONNX opset 17 FP32 graph has input `images [1,3,640,640]` and output `predictions [1,14,8400]`. These are assertions in the export code. Runtime verifies the graph’s actual names, shapes and types. Preprocessing is EXIF-aware RGB letterboxing with bilinear resizing, padding 114 and float32 normalization. Postprocessing uses class-score filtering at 0.25, class-aware NMS at 0.45, and maps boxes back into the EXIF-oriented image. The parity report compares decoded boxes, classes and scores and records raw tensor deltas per fixture. Quantization is deferred until a measured need exists.

Once the export and parity are reviewed, run these in a fresh ONNX-only evaluation Python environment with NumPy, Pillow, ONNX Runtime and psutil. Install pycocotools separately only for `--coco`. Add `--coco <approved-annotations.json>` for a labeled set. Use category IDs 0–9, EXIF-oriented original coordinates and exact fixture basenames.

```powershell
$photos = Get-ChildItem ml-training/image-model/fixtures -File | Where-Object Extension -in '.jpg','.png','.webp' | Select-Object -ExpandProperty FullName
python ml-training/image-model/benchmark.py --model ml-training/image-model/results/run/damage.fp32.onnx --negative car-negative.jpg --negative unrelated-negative.png @photos
$env:PYTHONPATH = 'ai-service'
python ml-training/image-model/benchmark.py --model ml-training/image-model/results/run/damage.fp32.onnx --nlp-dir ai-service/model-artifacts @photos
```

## Resource decision

Existing DistilBERT INT8 measurements are **135,757,395 bytes** for the graph, **294,699,008 bytes** sampled Kaggle peak RSS, **351,072,256 bytes** local FastAPI peak working set and **51.05/69.99 ms** local p50/p95. The image checkpoint is 6,234,410 bytes on disk. Disk sizes cannot establish the detector's runtime memory or how it shares memory with NLP. The prepared benchmark measures image-only and interleaved image/NLP workloads, one CPU thread per model, with session startup, p50/p95 and process peak memory. Both the image and combined measurements are pending. Validate combined startup and steady-state RSS, concurrent traffic and restarts under the existing Northflank service limits before any deployment.

If evaluating a replacement, require an explicit weight and dataset rights chain and a non-pickle release. Measure the clean pretrained baseline before deciding whether fine-tuning is justified. For a later zero-cost fine-tune, label opt-in or appropriately licensed roadside images, record licensing and train/validation/test group assignments, keep an independent held-out set, and compare baseline versus fine-tuned class recall, false detections and combined CPU use. Use free Kaggle GPU resources only after confirming that the dataset and weights may be uploaded there. No training was started here.

## Checks run locally

```powershell
git hash-object ml-training/image-model/best.pt ml-training/image-model/training_config.json
Get-FileHash ml-training/image-model/best.pt,ml-training/image-model/training_config.json
python ml-training/image-model/inspect_checkpoint.py ml-training/image-model/best.pt ml-training/image-model/training_config.json
python ml-training/image-model/fetch_fixtures.py
python -m unittest discover -s ml-training/image-model -p test_evaluation.py -v
python -m compileall -q ml-training/image-model
```

Four focused tests passed. The tests cover exact hashes and static checkpoint metadata, image normalization, suppression and inverse box geometry, and rejection of malformed graph output. Synthetic tensors exercise the decoding code only.
