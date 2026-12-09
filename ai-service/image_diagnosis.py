"""Loopback-only vehicle image inference with verified ONNX graphs."""

import ast
import hashlib
import logging
import os
from dataclasses import dataclass, replace
from io import BytesIO
from pathlib import Path

import anyio
from starlette.concurrency import run_in_threadpool

SIZE = 640
MAX_FILE_BYTES = 5 * 1024 * 1024
MAX_PIXELS = 16_000_000
LOGGER = logging.getLogger(__name__)
SOURCE = "colcar-onnx"
PILOT_SOURCE = "flat-tyre-pilot-onnx"


@dataclass(frozen=True)
class ModelSpec:
    file: str
    sha256: str
    task: str
    labels: tuple[str, ...]
    rows: int
    size: int = SIZE

    @property
    def candidates(self):
        return sum((self.size // stride) ** 2 for stride in (8, 16, 32))


MODELS = {
    "tyre": ModelSpec(
        "tyres_defect_model.onnx",
        "66add98d8a0aa8e86a09781f86b5f7a0811d654d847fa998d856edb4ffc5bef6",
        "detect", ("Bulge", "Cracks", "Flat spots", "Good", "Pitting", "Puncture"), 10,
    ),
    "car": ModelSpec(
        "car_defects_model.onnx",
        "8cd9bd96c22491ce5f09b7f5124259e11dd53cf52f8e8665f50d53584578042a",
        "segment", ("crack", "dent", "glass_shatter", "lamp_broken", "scratch", "tire_flat"), 42,
    ),
}
PILOT = ModelSpec("onraasta-flat-tyre.onnx", "", "detect", ("flat_tire", "vehicle_context"), 6, 416)


class InvalidPhoto(ValueError):
    pass


def prepare_photo(payload, size=SIZE):
    import numpy as np
    from PIL import Image, ImageOps, UnidentifiedImageError

    try:
        with Image.open(BytesIO(payload), formats=["JPEG", "PNG", "WEBP"]) as source:
            width, height = source.size
            if not (32 <= width <= 8192 and 32 <= height <= 8192 and width * height <= MAX_PIXELS):
                raise InvalidPhoto("Image dimensions are outside the supported range")
            if getattr(source, "is_animated", False):
                raise InvalidPhoto("Animated images are unsupported")
            photo = ImageOps.exif_transpose(source).convert("RGB")
    except (UnidentifiedImageError, Image.DecompressionBombError, OSError, SyntaxError, ValueError) as error:
        if isinstance(error, InvalidPhoto):
            raise
        raise InvalidPhoto("Use a valid JPEG, PNG or WebP photo") from error
    # Letterbox and inverse geometry adapted from the Prompt 9 detector utility.
    width, height = photo.size
    gain = min(size / width, size / height)
    resized = max(1, round(width * gain)), max(1, round(height * gain))
    left, top = (size - resized[0]) // 2, (size - resized[1]) // 2
    canvas = Image.new("RGB", (size, size), (114, 114, 114))
    canvas.paste(photo.resize(resized, Image.Resampling.BILINEAR), (left, top))
    tensor = np.ascontiguousarray(np.asarray(canvas).transpose(2, 0, 1)[None], dtype=np.float32)
    return tensor / np.float32(255), (width, height, gain, left, top)


def iou(box, others):
    import numpy as np

    span = np.maximum(np.minimum(box[2:], others[:, 2:]) - np.maximum(box[:2], others[:, :2]), 0)
    intersection = np.prod(span, axis=1)
    areas = np.prod(np.maximum(others[:, 2:] - others[:, :2], 0), axis=1)
    union = np.prod(np.maximum(box[2:] - box[:2], 0)) + areas - intersection
    return np.divide(intersection, union, out=np.zeros_like(intersection), where=union > 0)


def decode(output, spec, geometry, confidence):
    import numpy as np

    if output.shape != (1, spec.rows, spec.candidates):
        raise ValueError("Unexpected YOLO output shape")
    values = output[0, :4 + len(spec.labels)].T
    scores = values[:, 4:]
    if not np.isfinite(values).all() or np.any((scores < 0) | (scores > 1)):
        raise ValueError("Expected finite YOLO boxes and post-sigmoid class scores")
    ids, strengths = scores.argmax(axis=1), scores.max(axis=1)
    selected = (strengths >= confidence) & (values[:, 2:4] > 0).all(axis=1)
    xy, extent = values[selected, :2], values[selected, 2:4] / 2
    boxes = np.concatenate((xy - extent, xy + extent), axis=1)
    ids, strengths = ids[selected], strengths[selected]
    order = np.argsort(-strengths, kind="stable")
    width, height, gain, left, top = geometry
    detections = []
    while len(order) and len(detections) < 50:
        head, tail = order[0], order[1:]
        overlap = (ids[tail] == ids[head]) & (iou(boxes[head], boxes[tail]) > 0.45)
        order = tail[~overlap]
        box = ((boxes[head] - (left, top, left, top)) / gain).clip(0, (width, height, width, height))
        if np.all(box[2:] > box[:2]):
            detections.append({"class": spec.labels[ids[head]], "confidence": float(strengths[head]),
                               "bbox": box.tolist()})
    return detections


class Detector:
    def __init__(self, path, spec, threads):
        import onnxruntime as ort

        with path.open("rb") as model:
            if hashlib.file_digest(model, "sha256").hexdigest() != spec.sha256:
                raise ValueError("Model does not match the pinned image artifact")
        options = ort.SessionOptions()
        options.intra_op_num_threads = threads
        options.inter_op_num_threads = 1
        options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
        options.add_session_config_entry("session.intra_op.allow_spinning", "0")
        if spec.labels == PILOT.labels:
            options.enable_cpu_mem_arena = False
            options.enable_mem_pattern = False
        self.session = ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])
        nodes = self.session.get_inputs() + self.session.get_outputs()
        expected = [("images", [1, 3, spec.size, spec.size]), ("output0", [1, spec.rows, spec.candidates])]
        if spec.task == "segment":
            expected.append(("output1", [1, 32, 160, 160]))
        metadata = self.session.get_modelmeta().custom_metadata_map
        if ([(node.name, node.shape) for node in nodes] != expected or
                any(node.type != "tensor(float)" for node in nodes) or
                metadata.get("task") != spec.task or
                ast.literal_eval(metadata.get("names", "{}")) != dict(enumerate(spec.labels)) or
                ast.literal_eval(metadata.get("args", "{}")).get("nms") is not False):
            raise ValueError("Unexpected image model metadata or tensor signature")
        self.spec = spec

    def detect(self, tensor, geometry, confidence):
        output, = self.session.run(["output0"], {"images": tensor})
        return decode(output, self.spec, geometry, confidence)


class ImageDiagnosis:
    def __init__(self, slots=None):
        self.detectors = {}
        self.slots = slots if slots is not None else anyio.Semaphore(1)
        self.uploads = anyio.Semaphore(1)
        self.context_confidence = 0.50

    async def load(self):
        if os.getenv("ONRAASTA_TEXT_ONLY") == "1":
            return
        enabled = tuple(dict.fromkeys(name.strip() for name in
                                      os.getenv("ONRAASTA_IMAGE_MODELS", "").split(",") if name.strip()))
        if not enabled:
            return
        try:
            threads = int(os.getenv("ONRAASTA_IMAGE_THREADS", "1"))
            models = MODELS
            if enabled == ("pilot",):
                checksum = os.getenv("ONRAASTA_IMAGE_PILOT_SHA256", "").strip().lower()
                if len(checksum) != 64 or any(char not in "0123456789abcdef" for char in checksum):
                    raise ValueError("A pinned pilot SHA-256 is required")
                self.context_confidence = float(os.getenv("ONRAASTA_IMAGE_CONTEXT_CONFIDENCE", "0.50"))
                if not 0.25 <= self.context_confidence <= 1:
                    raise ValueError("Image context confidence must be between 0.25 and 1")
                models = {"pilot": replace(PILOT, sha256=checksum)}
            if not 1 <= threads <= 8 or any(name not in models for name in enabled):
                raise ValueError("Invalid image model names or thread count")
            default_directory = Path(__file__).resolve().parent / "model-artifacts" / "colcar"
            directory = Path(os.getenv("ONRAASTA_IMAGE_MODEL_DIR", str(default_directory)))
        except ValueError as error:
            LOGGER.error("Image diagnosis configuration rejected: %s", error)
            return
        for name in enabled:
            try:
                confidence = float(os.getenv(f"ONRAASTA_IMAGE_{name.upper()}_CONFIDENCE", "0.50"))
                if not 0.25 <= confidence <= 1:
                    raise ValueError("Image confidence must be between 0.25 and 1")
                spec = models[name]
                model_path = Path(os.getenv(f"ONRAASTA_IMAGE_{name.upper()}_PATH", str(directory / spec.file)))
                self.detectors[name] = (await run_in_threadpool(Detector, model_path, spec, threads), confidence)
            except Exception as error:
                LOGGER.error("Image detector %s unavailable (%s)", name, type(error).__name__)

    def predict(self, images):
        if "pilot" in self.detectors:
            return self.predict_pilot(images)
        detections = []
        for index, payload in enumerate(images):
            tensor, geometry = prepare_photo(payload)
            for name, (detector, confidence) in self.detectors.items():
                for detection in detector.detect(tensor, geometry, confidence):
                    detections.append({**detection, "image_index": index, "model": name})
        flat = any(row["model"] == "car" and row["class"] == "tire_flat" for row in detections)
        return {"source": SOURCE, "detections": detections,
                "combined_fault_class": "flat_tire" if flat else "unknown"}

    def predict_pilot(self, images):
        detector, flat_confidence = self.detectors["pilot"]
        detections, outcomes = [], []
        for index, payload in enumerate(images):
            tensor, geometry = prepare_photo(payload, PILOT.size)
            rows = detector.detect(tensor, geometry, min(flat_confidence, self.context_confidence))
            status = "uncertain"
            for row in rows:
                if row["class"] == "flat_tire" and row["confidence"] >= flat_confidence:
                    detections.append({**row, "image_index": index, "model": "pilot"})
                    status = "flat_detected"
                elif (row["class"] == "vehicle_context" and row["confidence"] >= self.context_confidence
                      and status == "uncertain"):
                    status = "no_supported_fault"
            outcomes.append(status)
        return {"source": PILOT_SOURCE, "detections": detections, "photo_outcomes": outcomes,
                "combined_fault_class": "flat_tire" if detections else "unknown"}
