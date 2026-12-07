# OnRaasta multilingual DistilBERT training

This directory contains an isolated training and evaluation pipeline. Its SDS settings follow the supplied requirements and the IDs in the repository’s `ai-service/data/cost_ranges.json` and backend request validation. A completed Kaggle model is now used by the separate [CPU inference service](../ai-service/README.md).

## Labels and rejection

Model IDs follow this fixed order. All classes have 500 draft examples, split as 400 train, 50 validation and 50 test.

| ID | Fault class | Mechanic skill |
|---:|---|---|
| 0 | `flat_tire` | Tyre Specialist |
| 1 | `dead_battery` | Auto Electrician |
| 2 | `engine_overheating` | Engine Specialist |
| 3 | `oil_leak` | General Mechanic |
| 4 | `brake_failure` | Brake Specialist |
| 5 | `transmission_issue` | Transmission Specialist |
| 6 | `electrical_fault` | Auto Electrician |
| 7 | `fuel_problem` | General Mechanic |
| 8 | `ac_fault` | AC Specialist |
| 9 | `suspension_issue` | Suspension Specialist |
| 10 | `coolant_leak` | Engine Specialist |
| 11 | `unknown` | General Mechanic |

The current endpoint returns `unknown` as a keyword-miss fallback. This draft trains it as the 12th explicit class from ambiguous and unrelated descriptions. At inference, a top prediction of `unknown` is rejected at any score. A known prediction is accepted at softmax confidence **0.65 or higher**. Below that cutoff the policy also returns `unknown`, displayed as **Could not determine**. Softmax confidence is a model score and requires calibration and field validation. The policy does not establish that a fault is safe to ignore.

The selected checkpoint starts from `distilbert/distilbert-base-multilingual-cased` at revision `45c032ab32cc946ad88a166f7cb282f58c753c2e`, Apache-2.0. The base model is pretrained on a multilingual corpus including English and Urdu. Roman Urdu and mixed user descriptions are explicitly covered in this draft and need separate measured evaluation. [Hugging Face model card](https://huggingface.co/distilbert/distilbert-base-multilingual-cased) · [Revision metadata](https://huggingface.co/api/models/distilbert/distilbert-base-multilingual-cased)

## Reproduce and verify data

Run from the repository root with Python 3.11. Data preparation and its tests use the standard library.

```powershell
python ml-training/prepare_dataset.py
python ml-training/prepare_dataset.py --check
python -m unittest discover -s ml-training/tests -v
```

The 6,000-row development draft has 4,800 training, 600 validation and 600 test examples. The draft totals 1,500 each in English, Roman Urdu, Urdu script and mixed text. The challenge adds 56 rows. The manifest records split hashes and detailed counts. [Dataset provenance and review requirements](data/README.md) · [Dataset manifest](data/draft/manifest.json)

The split assigns ten scenario families per class to eight train, one validation and one test family with seed 42 before expansion. All renditions and spelling variants travel together. The generator assigns a distinct wrapper inventory to each split and checks IDs, normalized exact duplicates, scenario groups and templates across all records. It checks character-trigram Jaccard similarity at 0.80 across the 360 source renditions and 56 challenge descriptions. It fails on cross-split candidates and records remaining candidates. Surface similarity cannot detect every paraphrase or related symptom. Near-duplicate auditing focuses on source descriptions since directly comparing all wrappers overstates shared phrasing. Development scores describe synthetic variation over 120 underlying families.

## Exact Kaggle steps

1. From `E:\OnRaasta`, create the upload ZIP. The command lists its inputs explicitly and excludes all previous model runs, credentials and project files.

   ```powershell
   New-Item -ItemType Directory -Force ml-training/artifacts | Out-Null
   python -m zipfile -c ml-training/artifacts/onraasta-training.zip ml-training/config.py ml-training/prepare_dataset.py ml-training/train.py ml-training/evaluate.py ml-training/export.py ml-training/cpu_inference.py ml-training/benchmark.py ml-training/requirements.txt ml-training/requirements-inference.txt ml-training/data
   ```

2. In Kaggle **Datasets**, create a new private dataset, upload `ml-training/artifacts/onraasta-training.zip`, and create the dataset. The notebook supports both the extracted dataset and a mounted ZIP with that filename. [Kaggle Datasets](https://www.kaggle.com/docs/datasets)
3. In **Code**, create a notebook and import `ml-training/onraasta_distilbert_kaggle.ipynb` through **File → Import Notebook** or the notebook upload control. Attach the dataset through **Add Input**. In the notebook settings select an available GPU accelerator and turn **Internet** on for dependency and pretrained weight downloads. Kaggle account verification or available GPU quota may apply. [Kaggle Notebooks](https://www.kaggle.com/docs/notebooks)
4. Run all cells in order in a fresh session. The notebook checks GPU availability and the draft hashes, inspects counts, fine-tunes, scores each held-out split, exports ONNX and benchmarks each variant in its own CPU process. If GPU memory is insufficient, change batch size from 8 to 4 and use a new `RUN` directory. Start a fresh session if Python reports a package conflict with an already imported module.
5. Download `/kaggle/working/onraasta-fault-model.zip` from the notebook file or output panel, or save a version and download it from the saved run’s **Output** tab. Keep the bundle out of Git. Save the reports with the FYP evidence and keep the model artifact in controlled storage until its distribution and memory footprint are reviewed.

### Kaggle Python 3.13 compatibility

On the Kaggle Python 3.13 image used for the completed run, replace the NumPy 1.26.4 pin with **2.1.3**. Set the following before any Transformers import, in a fresh session. These settings apply only to the Kaggle training workflow.

```python
import os

os.environ["USE_TORCH"] = "1"
os.environ["USE_TF"] = "0"
os.environ["USE_FLAX"] = "0"
```

In the notebook setup cell, after locating `PIPELINE` and `WORK`, install from a writable copy of the requirements with the updated pin. Keep Kaggle's compatible PyTorch build.

```python
requirements = WORK / "onraasta-kaggle-requirements.txt"
requirements.write_text(
    (PIPELINE / "requirements.txt").read_text().replace("numpy==1.26.4", "numpy==2.1.3"),
    encoding="utf-8",
)
subprocess.run([sys.executable, "-m", "pip", "install", "-r", str(requirements)], check=True)
```

### Local commands

Use the same scripts locally with Python 3.11 and a compatible PyTorch 2.6–2.10 build. Select the build that matches the installed accelerator, or use CPU for debugging. These dependencies are separate from FastAPI. An equivalent example from the repository root follows. [PyTorch installation](https://pytorch.org/get-started/locally/) · [Transformers Trainer 4.51.3](https://huggingface.co/docs/transformers/v4.51.3/en/main_classes/trainer)

```powershell
python -m venv ml-training/.venv
# Install the suitable PyTorch build in this environment before installing the rest.
ml-training/.venv/Scripts/python.exe -m pip install -r ml-training/requirements.txt
ml-training/.venv/Scripts/python.exe ml-training/train.py --output ml-training/artifacts/demo --batch-size 8 --epochs 3
ml-training/.venv/Scripts/python.exe ml-training/export.py --checkpoint ml-training/artifacts/demo/model --output ml-training/artifacts/demo/onnx
ml-training/.venv/Scripts/python.exe ml-training/benchmark.py --model ml-training/artifacts/demo/onnx/model.onnx --output ml-training/artifacts/demo/reports/benchmark-fp32.json
```

If the INT8 artifact exists, run the benchmark in a second process with `--model .../model.int8.onnx` and another output name.

## Evaluation and output

Training uses a 128-token maximum, AdamW and a starting learning rate of 2e-5, batches of eight per device with two gradient accumulation steps, three epochs, distinct training and split seeds recorded in metadata (both default to 42), and mixed precision on supported GPUs. Validation macro F1 selects the checkpoint. The test and challenge metrics are calculated on the frozen best checkpoint and cannot affect checkpoint selection. The evaluation code reports raw argmax accuracy, macro and weighted precision, recall and F1, per-class metrics, a fixed-order confusion matrix and language slices. It also reports coverage, accepted accuracy, known rejection and negative false acceptance at 0.65 plus a descriptive threshold sweep. Use validation for any future threshold tuning and reserve new held-out data for confirming a changed threshold.

The output includes `model/model.safetensors`, tokenizer, Transformer configuration, stable label mapping and metadata. The export adds a dynamic batch/sequence ONNX opset 17 CPU graph, an optional INT8 variant and a parity report. FP32 parity checks logits and deployed decisions. INT8 parity records score and decision differences and any failed quantization attempts. The notebook calls `evaluate.py --model … --output …` for each ONNX variant to measure accuracy and rejection on the full held-out splits before choosing a deployment artifact. [ONNX Runtime quantization](https://onnxruntime.ai/docs/performance/model-optimizations/quantization.html)

`cpu_inference.py` is a standalone CPU adapter using ONNX Runtime and the exported fast tokenizer. The benchmark measures warm batch-one end-to-end p50/p95 latency, package size, session startup and sampled process RSS. Its process memory includes the tokenizer and session and misses peaks shorter than the sampling interval. Recheck peak memory, cold start, concurrency and timeouts in an environment matching the Northflank allocation before adding dependencies to FastAPI. Preserve the existing `fault_class`, `confidence`, `cost_range` and `skill_required` response fields, sourcing cost and mechanic skill from the existing file by the final class.

The completed run's reports and exports are in the locally supplied archive. See the [measured results and deployment prerequisites](../ai-service/README.md) before relying on either export.
