"""Metrics and diagnosis rejection policy used by training and export."""

import json
from pathlib import Path

from config import LABELS, LABEL_TO_ID, THRESHOLD, UNKNOWN


def softmax(logits):
    import numpy as np

    scores = np.asarray(logits, dtype=np.float64)
    if scores.ndim != 2 or scores.shape[1] != len(LABELS) or not np.isfinite(scores).all():
        raise ValueError("Expected finite logits with one column per diagnosis label.")
    scores = np.exp(scores - scores.max(axis=1, keepdims=True))
    return scores / scores.sum(axis=1, keepdims=True)


def accepts(label_id, score, threshold=THRESHOLD):
    return label_id != LABEL_TO_ID[UNKNOWN] and score >= threshold


def threshold_metrics(rows, targets, predictions, confidence, threshold=THRESHOLD):
    accepted = [accepts(label, score, threshold) for label, score in zip(predictions, confidence)]
    known = [index for index, row in enumerate(rows) if row["label"] != UNKNOWN]
    negatives = [index for index, row in enumerate(rows) if row["label"] == UNKNOWN]

    def fraction(numerator, denominator):
        return float(numerator / denominator) if denominator else None

    accepted_count = sum(accepted)
    groups = {}
    for kind in sorted({rows[index]["kind"] for index in negatives}):
        indices = [index for index in negatives if rows[index]["kind"] == kind]
        groups[kind] = {
            "n": len(indices),
            "false_accept_rate": fraction(sum(accepted[index] for index in indices), len(indices)),
        }
    return {
        "threshold": threshold, "n": len(rows), "accepted": accepted_count,
        "coverage": fraction(accepted_count, len(rows)),
        "accepted_accuracy": fraction(sum(
            bool(keep and truth == prediction)
            for keep, truth, prediction in zip(accepted, targets, predictions)
        ), accepted_count),
        "known_false_rejection_rate": fraction(sum(not accepted[index] for index in known), len(known)),
        "negative_rejection_rate": fraction(sum(not accepted[index] for index in negatives), len(negatives)),
        "explicit_unknown_predictions": sum(int(label) == LABEL_TO_ID[UNKNOWN] for label in predictions),
        "known_argmax_below_threshold": sum(
            int(label) != LABEL_TO_ID[UNKNOWN] and float(score) < threshold
            for label, score in zip(predictions, confidence)
        ),
        "negative_kinds": groups,
    }


def aggregate(targets, predictions):
    from sklearn.metrics import accuracy_score, precision_recall_fscore_support

    scores = {"accuracy": float(accuracy_score(targets, predictions))}
    for average in ("macro", "weighted"):
        precision, recall, f1, _ = precision_recall_fscore_support(
            targets, predictions, average=average, labels=list(range(len(LABELS))), zero_division=0,
        )
        scores.update({
            f"{average}_precision": float(precision), f"{average}_recall": float(recall),
            f"{average}_f1": float(f1),
        })
    return scores


def evaluate_split(rows, logits):
    from sklearn.metrics import classification_report, confusion_matrix

    probabilities = softmax(logits)
    targets = [LABEL_TO_ID[row["label"]] for row in rows]
    predictions = probabilities.argmax(axis=1).tolist()
    confidence = probabilities.max(axis=1).tolist()
    if len(predictions) != len(rows):
        raise ValueError("Prediction and evaluation row counts differ.")
    ids = list(range(len(LABELS)))
    by_language = {}
    for language in sorted({row["language"] for row in rows}):
        indices = [index for index, row in enumerate(rows) if row["language"] == language]
        group_targets = [targets[index] for index in indices]
        group_predictions = [predictions[index] for index in indices]
        by_language[language] = {
            "n": len(indices), **aggregate(group_targets, group_predictions),
            "policy": threshold_metrics([rows[index] for index in indices], group_targets,
                                        group_predictions, [confidence[index] for index in indices]),
        }
    return {
        "n": len(rows), "raw_argmax": aggregate(targets, predictions),
        "per_class": classification_report(
            targets, predictions, labels=ids, target_names=LABELS, output_dict=True, zero_division=0,
        ),
        "confusion_matrix": {
            "actual_rows_predicted_columns": list(LABELS),
            "counts": confusion_matrix(targets, predictions, labels=ids).tolist(),
        },
        "by_language": by_language,
        "sds_policy": threshold_metrics(rows, targets, predictions, confidence),
        "threshold_sweep": [
            threshold_metrics(rows, targets, predictions, confidence, threshold)
            for threshold in (0.0, 0.40, 0.50, THRESHOLD, 0.75, 0.85, 0.95)
        ],
    }


def write_json(path: Path, payload):
    path.write_text(json.dumps(payload, sort_keys=True, indent=2, allow_nan=False) + "\n", encoding="utf-8")


def evaluate_onnx(model, dataset, output, *, threads=1):
    import numpy as np

    from cpu_inference import CpuClassifier
    from prepare_dataset import read_split

    classifier = CpuClassifier(model, threads=threads)
    for split in ("validation", "test", "challenge"):
        rows = read_split(dataset, split)
        logits = np.concatenate([
            classifier.logits([row["text"] for row in rows[offset:offset + 16]])
            for offset in range(0, len(rows), 16)
        ])
        write_json(output / f"{model.stem}-{split}.json", evaluate_split(rows, logits))


if __name__ == "__main__":
    import argparse

    from config import ROOT

    parser = argparse.ArgumentParser(description="Measure one ONNX artifact on all held-out splits.")
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, default=ROOT / "data" / "draft")
    parser.add_argument("--threads", type=int, default=1)
    args = parser.parse_args()
    evaluate_onnx(args.model, args.dataset, args.output, threads=args.threads)
