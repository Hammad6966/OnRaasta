"""Evaluate a reviewed CPU ONNX export, optionally with trusted OnRaasta NLP loaded."""

import argparse
import contextlib
import io
import json
import math
import statistics
import sys
import time
from collections import Counter
from pathlib import Path

import numpy as np
import psutil

from detector import CONFIDENCE, NMS_IOU, decode, iou, open_onnx, preprocess
from inspect_checkpoint import sha256


def metrics(coco_file, results):
    from pycocotools.coco import COCO
    from pycocotools.cocoeval import COCOeval

    with contextlib.redirect_stdout(io.StringIO()):
        truth = COCO(str(coco_file))
        image_ids = {row["file_name"]: row["id"] for row in truth.dataset["images"]}
        if len(image_ids) != len(truth.dataset["images"]) or set(image_ids) != set(results):
            raise ValueError("COCO annotations must cover exactly the evaluated images.")
        if set(truth.getCatIds()) != set(range(10)):
            raise ValueError("Use the pinned class IDs 0–9 in COCO categories.")
        if any(ann.get("iscrowd") or ann.get("ignore") for ann in truth.dataset["annotations"]):
            raise ValueError("The fixed-threshold summary requires reviewed, non-crowd boxes.")
        if not truth.dataset["annotations"]:
            raise ValueError("Precision and mAP require positive ground-truth boxes.")
        truth.dataset.setdefault("info", {})

        detection_rows = []
        counts = {index: Counter() for index in range(10)}
        for name, detections in results.items():
            image_id = image_ids[name]
            annotations = truth.imgToAnns[image_id]
            matched = set()
            for annotation in annotations:
                counts[annotation["category_id"]]["ground_truth"] += 1
            for row in detections:
                x, y, right, bottom = row["xyxy"]
                category, score = row["class_id"], row["score"]
                detection_rows.append({"image_id": image_id, "category_id": category,
                                       "bbox": [x, y, right - x, bottom - y], "score": score})
                if score < CONFIDENCE:
                    continue
                choices = [box for box in annotations if box["category_id"] == category and box["id"] not in matched]
                overlaps = iou(np.asarray(row["xyxy"]), np.array([
                    [a, b, a + c, b + d] for a, b, c, d in (box["bbox"] for box in choices)
                ])) if choices else []
                if len(overlaps) and max(overlaps) >= 0.5:
                    matched.add(choices[int(np.argmax(overlaps))]["id"])
                    counts[category]["tp"] += 1
                else:
                    counts[category]["fp"] += 1
        if detection_rows:
            predicted = truth.loadRes(detection_rows)
        else:
            predicted = COCO()
            predicted.dataset = {**truth.dataset, "annotations": []}
            predicted.createIndex()
        evaluator = COCOeval(truth, predicted, "bbox")
        evaluator.evaluate()
        evaluator.accumulate()
        evaluator.summarize()

    def ratio(num, denom):
        return num / denom if denom else None

    def mean(precisions):
        valid = precisions[precisions > -1]
        return float(valid.mean()) if valid.size else None

    per_class = {}
    for position, category in enumerate(evaluator.params.catIds):
        count = counts[category]
        precision = evaluator.eval["precision"][:, :, position, 0, -1]
        per_class[category] = {
            "support": count["ground_truth"],
            "precision_at_0.25_iou_0.50": ratio(count["tp"], count["tp"] + count["fp"]),
            "recall_at_0.25_iou_0.50": ratio(count["tp"], count["ground_truth"]),
            "ap50": mean(precision[0]), "ap50_95": mean(precision),
        }
    totals = sum(counts.values(), Counter())
    return {"map50": float(evaluator.stats[1]), "map50_95": float(evaluator.stats[0]),
            "micro_precision_at_0.25_iou_0.50": ratio(totals["tp"], totals["tp"] + totals["fp"]),
            "micro_recall_at_0.25_iou_0.50": ratio(totals["tp"], totals["ground_truth"]),
            "per_class": per_class}


def benchmark(args):
    process = psutil.Process()
    baseline = process.memory_info().rss
    nlp = None
    if args.nlp_dir:
        from diagnosis_model import OnnxDiagnosis

        nlp_started = time.perf_counter()
        nlp = OnnxDiagnosis(args.nlp_dir, "int8", 1)
        nlp_start_ms = (time.perf_counter() - nlp_started) * 1000
    started = time.perf_counter()
    session = open_onnx(args.model)
    startup_ms = (time.perf_counter() - started) * 1000
    if len({path.name for path in args.fixtures}) != len(args.fixtures):
        raise ValueError("Use unique fixture basenames.")
    predictions, metric_predictions = {}, {}
    for path in args.fixtures:
        tensor, geometry = preprocess(path)
        output, = session.run(["predictions"], {"images": tensor})
        predictions[path.name] = {"sha256": sha256(path), "detections": decode(output, geometry)}
        if args.coco:
            metric_predictions[path.name] = decode(output, geometry, confidence=0.001)
    for name in args.negative:
        if name not in predictions:
            raise ValueError(f"Negative fixture not found: {name}")

    durations, nlp_durations = [], []
    sample_text = "The pressure has gone from the front tyre."
    for index in range(args.iterations):
        path = args.fixtures[index % len(args.fixtures)]
        started = time.perf_counter()
        tensor, geometry = preprocess(path)
        output, = session.run(["predictions"], {"images": tensor})
        decode(output, geometry)
        durations.append((time.perf_counter() - started) * 1000)
        if nlp:
            started = time.perf_counter()
            nlp.predict(sample_text)
            nlp_durations.append((time.perf_counter() - started) * 1000)

    def latency(values):
        return {"p50": statistics.median(values),
                "p95": sorted(values)[math.ceil(len(values) * 0.95) - 1]}

    memory = process.memory_info()
    peak = getattr(memory, "peak_wset", None)
    if peak is None and sys.platform.startswith("linux"):
        import resource
        peak = resource.getrusage(resource.RUSAGE_SELF).ru_maxrss * 1024
    report = {
        "mode": "image+nlp-int8" if nlp else "image-only",
        "graph_bytes": args.model.stat().st_size, "input_shape": session.get_inputs()[0].shape,
        "output_shape": session.get_outputs()[0].shape, "threads_per_model": 1,
        "image_session_start_ms": startup_ms, "image_end_to_end_ms": latency(durations),
        "iterations": args.iterations, "baseline_rss_bytes": baseline,
        "steady_rss_bytes": memory.rss, "process_peak_rss_or_working_set_bytes": peak,
        "confidence": CONFIDENCE, "nms_iou": NMS_IOU, "fixtures": predictions,
        "detections_on_declared_negatives": {name: len(predictions[name]["detections"])
                                            for name in args.negative},
    }
    if nlp:
        report.update(nlp_startup_ms=nlp_start_ms, nlp_end_to_end_ms=latency(nlp_durations))
    if args.coco:
        report["annotated_metrics"] = metrics(args.coco, metric_predictions)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--nlp-dir", type=Path, help="Trusted, separately verified INT8 NLP package.")
    parser.add_argument("--iterations", type=int, default=100)
    parser.add_argument("--negative", action="append", default=[], help="Reviewed negative filename.")
    parser.add_argument("--coco", type=Path, help="Optional independent COCO annotations with category IDs 0–9.")
    parser.add_argument("fixtures", nargs="+", type=Path)
    args = parser.parse_args()
    if args.iterations < 1:
        parser.error("--iterations must be positive")
    benchmark(args)
