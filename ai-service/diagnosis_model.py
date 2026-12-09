"""Process-local ONNX Runtime classifier for the trained OnRaasta export."""

import asyncio
import json
import logging
import math
import os
import time
from functools import partial
from pathlib import Path

import anyio
from starlette.concurrency import run_in_threadpool

from model_artifacts import ArtifactError, DEFAULT_DIR, MODEL_FILES, verify_artifacts

LABELS = (
    "flat_tire", "dead_battery", "engine_overheating", "oil_leak", "brake_failure",
    "transmission_issue", "electrical_fault", "fuel_problem", "ac_fault",
    "suspension_issue", "coolant_leak", "unknown",
)
THRESHOLD = 0.65
MAX_LENGTH = 128
LOGGER = logging.getLogger(__name__)


class ModelUnavailable(Exception):
    pass


class ModelBusy(Exception):
    pass


async def run_inference(slots, predict, value, *, on_finish=None):
    """Hold the shared lane until native inference exits, even on client cancellation."""
    try:
        slots.acquire_nowait()
    except anyio.WouldBlock as error:
        if on_finish is not None:
            on_finish()
        raise ModelBusy from error

    def release():
        slots.release()
        if on_finish is not None:
            on_finish()

    try:
        future = asyncio.get_running_loop().run_in_executor(None, partial(predict, value))
    except BaseException:
        release()
        raise

    def completed(done):
        release()
        if not done.cancelled():
            done.exception()  # Observe errors if the requesting task has gone away.

    future.add_done_callback(completed)
    return await asyncio.shield(future)


def select_fault(label_id: int, confidence: float) -> str:
    label = LABELS[label_id]
    return label if confidence >= THRESHOLD else "unknown"


def probabilities(logits):
    if len(logits) != len(LABELS) or not all(math.isfinite(value) for value in logits):
        raise ValueError("Invalid classifier output")
    peak = max(logits)
    weights = [math.exp(value - peak) for value in logits]
    total = sum(weights)
    return [value / total for value in weights]


class OnnxDiagnosis:
    def __init__(self, directory: Path, variant: str, threads: int, profile: str | None = None):
        self.profile = profile or ("low-memory" if variant == "int8" else "reference")
        if self.profile not in {"low-memory", "reference"}:
            raise ValueError("ONRAASTA_DIAGNOSIS_PROFILE must be low-memory or reference")
        model_path = verify_artifacts(directory, variant)
        label_map = json.loads((directory / "labels.json").read_text(encoding="utf-8"))
        metadata = json.loads((directory / "metadata.json").read_text(encoding="utf-8"))
        if (label_map["id_to_label"] != list(LABELS) or
                label_map["label_to_id"] != {label: index for index, label in enumerate(LABELS)}):
            raise ValueError("Label mapping does not match the OnRaasta diagnosis contract")
        if (metadata["max_length"] != MAX_LENGTH or metadata["threshold"] != THRESHOLD or
                metadata["unknown_label"] != "unknown" or
                metadata["base_model"] != "distilbert/distilbert-base-multilingual-cased"):
            raise ValueError("Model metadata does not match the OnRaasta diagnosis contract")

        os.environ.setdefault("TOKENIZERS_PARALLELISM", "false")
        from tokenizers import Tokenizer
        import numpy as np
        import onnxruntime as ort

        self.numpy = np
        self.tokenizer = Tokenizer.from_file(str(directory / "tokenizer.json"))
        self.tokenizer.enable_truncation(max_length=MAX_LENGTH)
        self.tokenizer.no_padding()  # Single input per call, matching training's batch-one encoding.
        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        options.inter_op_num_threads = 1
        options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        options.graph_optimization_level = ort.GraphOptimizationLevel.ORT_ENABLE_ALL
        if self.profile == "low-memory":
            options.enable_cpu_mem_arena = False
            options.enable_mem_pattern = False
        options.add_session_config_entry("session.intra_op.allow_spinning", "0")
        self.session = ort.InferenceSession(
            str(model_path), options, providers=["CPUExecutionProvider"],
        )
        if ({node.name: node.type for node in self.session.get_inputs()} !=
                {"input_ids": "tensor(int64)", "attention_mask": "tensor(int64)"}):
            raise ValueError("Unexpected ONNX input signature")
        self.predict("OnRaasta model readiness check")

    def scores(self, text: str) -> list[float]:
        token = self.tokenizer.encode(text)
        output, = self.session.run(["logits"], {
            "input_ids": self.numpy.asarray([token.ids], dtype=self.numpy.int64),
            "attention_mask": self.numpy.asarray([token.attention_mask], dtype=self.numpy.int64),
        })
        if output.shape != (1, len(LABELS)):
            raise ValueError("Unexpected ONNX output shape")
        return probabilities(output[0].tolist())

    def predict(self, text: str) -> tuple[str, float]:
        scores = self.scores(text)
        index = max(range(len(scores)), key=scores.__getitem__)
        return select_fault(index, scores[index]), scores[index]


def bounded_int(name: str, maximum: int) -> int:
    value = int(os.getenv(name, "1"))
    if not 1 <= value <= maximum:
        raise ValueError(f"{name} must be between 1 and {maximum}")
    return value


class DiagnosisRuntime:
    def __init__(self):
        self.variant = "int8"
        self.classifier = None
        self.slots = None
        self.initialization_ms = None

    async def load(self):
        if self.ready:
            return
        try:
            self.slots = anyio.Semaphore(bounded_int("ONRAASTA_DIAGNOSIS_CONCURRENCY", 8))
            variant = os.getenv("ONRAASTA_DIAGNOSIS_VARIANT", "int8").strip().lower()
            if variant not in MODEL_FILES:
                raise ValueError("ONRAASTA_DIAGNOSIS_VARIANT must be int8 or fp32")
            self.variant = variant
            directory = Path(os.getenv("ONRAASTA_DIAGNOSIS_MODEL_DIR", str(DEFAULT_DIR)))
            threads = bounded_int("ONRAASTA_DIAGNOSIS_THREADS", 16)
            profile = os.getenv("ONRAASTA_DIAGNOSIS_PROFILE", "").strip().lower()
            started = time.perf_counter()
            self.classifier = await run_in_threadpool(OnnxDiagnosis, directory, variant, threads, profile)
            self.initialization_ms = (time.perf_counter() - started) * 1000
            LOGGER.info("Text diagnosis %s/%s loaded in %.0f ms", variant, self.classifier.profile,
                        self.initialization_ms)
        except ArtifactError as error:
            LOGGER.error("Text diagnosis artifacts unavailable: %s", error)
        except Exception as error:
            LOGGER.error("Unable to load the %s text diagnosis model (%s)", self.variant, type(error).__name__)

    @property
    def ready(self) -> bool:
        return self.classifier is not None

    async def predict(self, text: str) -> tuple[str, float]:
        if not self.ready:
            raise ModelUnavailable
        return await run_inference(self.slots, self.classifier.predict, text)
