"""Fine-tune, select by validation macro F1, then evaluate frozen weights."""

import argparse
import json
from pathlib import Path

from config import LABELS, LABEL_TO_ID, MAX_LENGTH, MODEL_ID, MODEL_LICENSE, MODEL_REVISION, ROOT, SEED, THRESHOLD
from evaluate import aggregate, evaluate_split, write_json
from prepare_dataset import read_split


def run(dataset, output, *, batch_size=8, epochs=3, seed=SEED):
    import accelerate
    import torch
    import transformers
    from torch.utils.data import Dataset
    from transformers import (AutoModelForSequenceClassification, AutoTokenizer, DataCollatorWithPadding,
                              Trainer, TrainingArguments, set_seed)

    if output.exists() and any(output.iterdir()):
        raise ValueError("Choose a new empty output directory.")
    output.mkdir(parents=True, exist_ok=True)
    set_seed(seed)
    tokenizer = AutoTokenizer.from_pretrained(MODEL_ID, revision=MODEL_REVISION, use_fast=True)
    model = AutoModelForSequenceClassification.from_pretrained(
        MODEL_ID, revision=MODEL_REVISION, use_safetensors=True,
        num_labels=len(LABELS), label2id=LABEL_TO_ID,
        id2label=dict(enumerate(LABELS)), attn_implementation="eager",
    )

    class EncodedSplit(Dataset):
        def __init__(self, rows):
            self.inputs = tokenizer([row["text"] for row in rows], truncation=True, max_length=MAX_LENGTH)
            self.labels = [LABEL_TO_ID[row["label"]] for row in rows]

        def __len__(self):
            return len(self.labels)

        def __getitem__(self, index):
            return {**{key: values[index] for key, values in self.inputs.items()}, "labels": self.labels[index]}

    def metrics(result):
        return aggregate(result.label_ids, result.predictions.argmax(axis=1))

    training = read_split(dataset, "train")
    validation = read_split(dataset, "validation")
    cuda = torch.cuda.is_available()
    bf16 = cuda and torch.cuda.is_bf16_supported()
    fp16 = cuda and not bf16 and torch.cuda.get_device_capability()[0] >= 7
    args = TrainingArguments(
        output_dir=str(output / "checkpoints"), eval_strategy="epoch", save_strategy="epoch",
        load_best_model_at_end=True, metric_for_best_model="macro_f1", greater_is_better=True,
        save_total_limit=2, report_to=[], learning_rate=2e-5, num_train_epochs=epochs,
        per_device_train_batch_size=batch_size, per_device_eval_batch_size=batch_size * 2,
        gradient_accumulation_steps=2, seed=seed, data_seed=seed, weight_decay=0.01,
        bf16=bf16, fp16=fp16, logging_steps=25, save_safetensors=True,
    )
    trainer = Trainer(
        model=model, args=args, processing_class=tokenizer,
        train_dataset=EncodedSplit(training), eval_dataset=EncodedSplit(validation),
        data_collator=DataCollatorWithPadding(tokenizer, pad_to_multiple_of=8 if cuda else None),
        compute_metrics=metrics,
    )
    result = trainer.train()
    model_dir = output / "model"
    trainer.save_model(model_dir)
    tokenizer.save_pretrained(model_dir)
    manifest = json.loads((dataset / "manifest.json").read_text(encoding="utf-8"))
    write_json(model_dir / "labels.json", {"id_to_label": list(LABELS), "label_to_id": LABEL_TO_ID})
    write_json(model_dir / "metadata.json", {
        "base_model": MODEL_ID, "base_revision": MODEL_REVISION, "base_license": MODEL_LICENSE,
        "threshold": THRESHOLD, "max_length": MAX_LENGTH, "unknown_label": "unknown",
        "rejection_message": "Could not determine", "seed": seed, "dataset": manifest,
        "best_checkpoint": Path(trainer.state.best_model_checkpoint).name,
        "validation_selection_metric": "macro_f1", "validation_best_score": trainer.state.best_metric,
        "learning_rate": args.learning_rate, "epochs": epochs, "batch_size_per_device": batch_size,
        "gradient_accumulation_steps": args.gradient_accumulation_steps,
        "device": str(args.device), "gpu": torch.cuda.get_device_name() if cuda else None,
        "precision": "bf16" if bf16 else "fp16" if fp16 else "fp32",
        "libraries": {"torch": torch.__version__, "transformers": transformers.__version__,
                      "accelerate": accelerate.__version__},
    })
    reports = output / "reports"
    reports.mkdir()
    write_json(reports / "training.json", {"metrics": result.metrics, "history": trainer.state.log_history})
    for split in ("validation", "test", "challenge"):
        rows = validation if split == "validation" else read_split(dataset, split)
        prediction = trainer.predict(EncodedSplit(rows), metric_key_prefix=split)
        write_json(reports / f"{split}.json", evaluate_split(rows, prediction.predictions))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dataset", type=Path, default=ROOT / "data" / "draft")
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--epochs", type=float, default=3)
    parser.add_argument("--seed", type=int, default=SEED)
    args = parser.parse_args()
    run(args.dataset, args.output, batch_size=args.batch_size, epochs=args.epochs, seed=args.seed)
