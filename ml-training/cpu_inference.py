"""Standalone CPU adapter for the exported ONNX package."""

import json
from pathlib import Path

from config import LABELS, MAX_LENGTH, THRESHOLD, UNKNOWN
from evaluate import accepts, softmax


class CpuClassifier:
    def __init__(self, model_path: Path, *, threads=1):
        import onnxruntime as ort
        from tokenizers import Tokenizer

        labels = json.loads((model_path.parent / "labels.json").read_text(encoding="utf-8"))
        metadata = json.loads((model_path.parent / "metadata.json").read_text(encoding="utf-8"))
        if labels["id_to_label"] != list(LABELS) or metadata["max_length"] != MAX_LENGTH:
            raise ValueError("Model package does not match the expected label order or input length.")
        self.threshold = metadata["threshold"]
        if self.threshold != THRESHOLD:
            raise ValueError("Model package does not contain the SDS confidence threshold.")
        self.tokenizer = Tokenizer.from_file(str(model_path.parent / "tokenizer.json"))
        pad_id = self.tokenizer.token_to_id("[PAD]")
        if pad_id is None:
            raise ValueError("Model tokenizer does not contain its padding token.")
        self.tokenizer.enable_truncation(max_length=MAX_LENGTH)
        self.tokenizer.enable_padding(pad_id=pad_id, pad_token="[PAD]")
        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        options.inter_op_num_threads = 1
        self.session = ort.InferenceSession(str(model_path), options, providers=["CPUExecutionProvider"])

    def logits(self, texts):
        import numpy as np

        tokens = self.tokenizer.encode_batch(texts)
        inputs = {
            "input_ids": np.asarray([row.ids for row in tokens], dtype=np.int64),
            "attention_mask": np.asarray([row.attention_mask for row in tokens], dtype=np.int64),
        }
        return self.session.run(["logits"], inputs)[0]

    def predict(self, texts):
        probabilities = softmax(self.logits(texts))
        predictions = []
        for row in probabilities:
            index = int(row.argmax())
            confidence = float(row[index])
            accepted = accepts(index, confidence, self.threshold)
            predictions.append({
                "label": LABELS[index] if accepted else UNKNOWN,
                "raw_label": LABELS[index], "confidence": confidence, "accepted": accepted,
            })
        return predictions
