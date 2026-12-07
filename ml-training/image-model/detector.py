"""Fixed-size YOLOv8 preprocessing, box decoding and ORT CPU evaluation helpers."""

from pathlib import Path

import numpy as np
from PIL import Image, ImageOps

SIZE = 640
INPUT_SHAPE = (1, 3, SIZE, SIZE)
OUTPUT_SHAPE = (1, 14, 8400)
CONFIDENCE = 0.25
NMS_IOU = 0.45


def preprocess(path: Path):
    with Image.open(path, formats=["JPEG", "PNG", "WEBP"]) as source:
        if source.width * source.height > 25_000_000:
            raise ValueError("Fixture exceeds the allowed pixel count.")
        image = ImageOps.exif_transpose(source).convert("RGB")
    width, height = image.size
    gain = min(SIZE / width, SIZE / height)
    resized = max(1, round(width * gain)), max(1, round(height * gain))
    left, top = (SIZE - resized[0]) // 2, (SIZE - resized[1]) // 2
    canvas = Image.new("RGB", (SIZE, SIZE), (114, 114, 114))
    canvas.paste(image.resize(resized, Image.Resampling.BILINEAR), (left, top))
    tensor = np.ascontiguousarray(np.asarray(canvas).transpose(2, 0, 1)[None], dtype=np.float32)
    return tensor / np.float32(255), (width, height, gain, left, top)


def iou(box, others):
    span = np.maximum(np.minimum(box[2:], others[:, 2:]) - np.maximum(box[:2], others[:, :2]), 0)
    intersection = np.prod(span, axis=1)
    areas = np.prod(np.maximum(others[:, 2:] - others[:, :2], 0), axis=1)
    union = np.prod(np.maximum(box[2:] - box[:2], 0)) + areas - intersection
    return np.divide(intersection, union, out=np.zeros_like(intersection), where=union > 0)


def decode(output, geometry, confidence=CONFIDENCE, limit=300):
    if output.shape != OUTPUT_SHAPE or not np.isfinite(output).all():
        raise ValueError(f"Unexpected or nonfinite YOLO output: {output.shape}")
    rows = output[0].T
    scores = rows[:, 4:]
    if np.any((scores < 0) | (scores > 1)):
        raise ValueError("Expected YOLOv8 post-sigmoid class scores.")
    ids, strengths = scores.argmax(axis=1), scores.max(axis=1)
    selected = (strengths >= confidence) & (rows[:, 2:4] > 0).all(axis=1)
    xy, extent = rows[selected, :2], rows[selected, 2:4] / 2
    boxes = np.concatenate((xy - extent, xy + extent), axis=1)
    ids, strengths = ids[selected], strengths[selected]
    order = np.argsort(-strengths, kind="stable")
    width, height, gain, left, top = geometry
    detections = []
    while len(order) and len(detections) < limit:
        head, tail = order[0], order[1:]
        overlap = (ids[tail] == ids[head]) & (iou(boxes[head], boxes[tail]) > NMS_IOU)
        order = tail[~overlap]
        box = (boxes[head] - (left, top, left, top)) / gain
        box = box.clip(0, (width, height, width, height))
        if np.all(box[2:] > box[:2]):
            detections.append({"class_id": int(ids[head]), "score": float(strengths[head]),
                               "xyxy": box.tolist()})
    return detections


def open_onnx(path):
    import onnxruntime as ort

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    options.inter_op_num_threads = 1
    options.execution_mode = ort.ExecutionMode.ORT_SEQUENTIAL
    options.add_session_config_entry("session.intra_op.allow_spinning", "0")
    session = ort.InferenceSession(str(path), options, providers=["CPUExecutionProvider"])
    signature = [(node.name, tuple(node.shape), node.type)
                 for node in session.get_inputs() + session.get_outputs()]
    if signature != [("images", INPUT_SHAPE, "tensor(float)"), ("predictions", OUTPUT_SHAPE, "tensor(float)")]:
        raise ValueError(f"Unexpected ONNX signature: {signature}")
    return session
