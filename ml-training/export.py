"""Export a trained DistilBERT checkpoint and compare CPU ONNX predictions."""

import argparse
import shutil
from pathlib import Path

from config import LABEL_TO_ID, MAX_LENGTH, ROOT, THRESHOLD, UNKNOWN
from evaluate import softmax, write_json
from prepare_dataset import read_split


def compare(reference, candidate):
    import numpy as np

    expected, actual = softmax(reference), softmax(candidate)
    expected_ids, actual_ids = expected.argmax(axis=1), actual.argmax(axis=1)
    expected_conf, actual_conf = expected.max(axis=1), actual.max(axis=1)
    unknown = LABEL_TO_ID[UNKNOWN]
    expected_policy = np.where((expected_ids != unknown) & (expected_conf >= THRESHOLD), expected_ids, unknown)
    actual_policy = np.where((actual_ids != unknown) & (actual_conf >= THRESHOLD), actual_ids, unknown)
    return {
        "n": len(expected_ids),
        "raw_agreement": float(np.mean(expected_ids == actual_ids)),
        "policy_agreement": float(np.mean(expected_policy == actual_policy)),
        "max_abs_logit_delta": float(np.max(np.abs(reference - candidate))),
        "max_abs_confidence_delta": float(np.max(np.abs(expected_conf - actual_conf))),
        "raw_disagreement_indices": np.flatnonzero(expected_ids != actual_ids).tolist(),
        "policy_disagreement_indices": np.flatnonzero(expected_policy != actual_policy).tolist(),
    }


def export(checkpoint, destination, dataset, *, threads=1):
    import numpy as np
    import onnx
    import torch
    from onnxruntime.quantization import QuantType, quantize_dynamic
    from transformers import AutoModelForSequenceClassification, AutoTokenizer

    from cpu_inference import CpuClassifier

    destination.mkdir(exist_ok=False, parents=True)
    torch.set_num_threads(threads)
    model = AutoModelForSequenceClassification.from_pretrained(
        checkpoint, local_files_only=True, attn_implementation="eager",
    ).cpu().eval()
    tokenizer = AutoTokenizer.from_pretrained(checkpoint, local_files_only=True)
    tokenizer.save_pretrained(destination)
    for name in ("labels.json", "metadata.json", "config.json"):
        shutil.copyfile(checkpoint / name, destination / name)

    class LogitsModel(torch.nn.Module):
        def __init__(self, classifier):
            super().__init__()
            self.classifier = classifier

        def forward(self, input_ids, attention_mask):
            return self.classifier(input_ids=input_ids, attention_mask=attention_mask).logits

    challenge = read_split(dataset, "challenge")
    heldout = read_split(dataset, "test")
    # One held-out example for each label/language pair plus all challenge examples.
    selected = {}
    for row in heldout:
        selected.setdefault((row["label"], row["language"]), row)
    rows = list(selected.values()) + challenge
    wrapper = LogitsModel(model).eval()
    example = tokenizer([row["text"] for row in rows[:2]], return_tensors="pt", padding=True,
                        truncation=True, max_length=MAX_LENGTH)
    fp32 = destination / "model.onnx"
    with torch.no_grad():
        torch.onnx.export(
            wrapper, (example["input_ids"], example["attention_mask"]), str(fp32),
            input_names=["input_ids", "attention_mask"], output_names=["logits"],
            dynamic_axes={"input_ids": {0: "batch", 1: "sequence"},
                          "attention_mask": {0: "batch", 1: "sequence"}, "logits": {0: "batch"}},
            opset_version=17, dynamo=False,
        )
    onnx.checker.check_model(str(fp32))

    batches = [[row["text"] for row in rows[offset:offset + 8]] for offset in range(0, len(rows), 8)]
    original_parts = []
    with torch.inference_mode():
        for texts in batches:
            inputs = tokenizer(texts, return_tensors="pt", padding=True, truncation=True, max_length=MAX_LENGTH)
            original_parts.append(model(**inputs).logits.numpy())
    original = np.concatenate(original_parts)

    def onnx_logits(path):
        classifier = CpuClassifier(path, threads=threads)
        return np.concatenate([classifier.logits(texts) for texts in batches])

    fp32_logits = onnx_logits(fp32)
    fp32_report = compare(original, fp32_logits)
    fp32_report["allclose_atol_1e-4_rtol_1e-4"] = bool(np.allclose(original, fp32_logits, atol=1e-4, rtol=1e-4))
    report = {
        "fixture_ids": [row["id"] for row in rows], "fp32": fp32_report, "threshold": THRESHOLD,
        "onnx_opset": 17,
    }
    parity_path = destination / "parity.json"
    write_json(parity_path, report)
    if not fp32_report["allclose_atol_1e-4_rtol_1e-4"] or fp32_report["policy_agreement"] != 1:
        raise RuntimeError(f"FP32 ONNX parity failed; inspect {parity_path}.")
    del example, wrapper, model

    int8 = destination / "model.int8.onnx"
    temporary = destination / "model.int8.pending.onnx"
    report["int8"] = {"status": "unavailable", "attempts": []}
    for ops in (["MatMul", "Gemm", "Gather"], ["MatMul", "Gemm"]):
        try:
            quantize_dynamic(str(fp32), str(temporary), weight_type=QuantType.QInt8,
                             op_types_to_quantize=ops, per_channel=False)
            onnx.checker.check_model(str(temporary))
            graph = onnx.load(str(temporary), load_external_data=False).graph
            quantized_nodes = sum(node.op_type in {"MatMulInteger", "DequantizeLinear", "QGemm"}
                                  for node in graph.node)
            del graph
            if not quantized_nodes:
                raise ValueError("The graph contains no recognized quantized operators.")
            int8_report = compare(original, onnx_logits(temporary))
        except Exception as error:
            report["int8"]["attempts"].append({"ops": ops, "error": repr(error)})
            temporary.unlink(missing_ok=True)
            continue
        temporary.replace(int8)
        report["int8"].update(int8_report, status="exported", ops=ops, quantized_nodes=quantized_nodes)
        break
    write_json(parity_path, report)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, default=ROOT / "data" / "draft")
    parser.add_argument("--threads", type=int, default=1)
    args = parser.parse_args()
    export(args.checkpoint, args.output, args.dataset, threads=args.threads)
