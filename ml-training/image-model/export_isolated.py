"""Run only inside the restricted offline evaluation container."""

import argparse
import json
from pathlib import Path

import numpy as np

from detector import INPUT_SHAPE, OUTPUT_SHAPE, decode, open_onnx, preprocess
from inspect_checkpoint import inspect


def load_verified(checkpoint):
    import torch
    from torch import nn
    from ultralytics.nn.modules.block import Bottleneck, C2f, DFL, SPPF
    from ultralytics.nn.modules.conv import Concat, Conv
    from ultralytics.nn.modules.head import Detect
    from ultralytics.nn.tasks import DetectionModel

    allowed = (DetectionModel, Conv, C2f, Bottleneck, SPPF, Concat, Detect, DFL,
               nn.Sequential, nn.ModuleList, nn.Conv2d, nn.BatchNorm2d, nn.SiLU,
               nn.Identity, nn.MaxPool2d, nn.Upsample)
    expected = {f"{value.__module__}.{value.__qualname__}" for value in allowed}
    unexpected = set(torch.serialization.get_unsafe_globals_in_checkpoint(checkpoint)) - expected
    if unexpected:
        raise ValueError(f"Unreviewed checkpoint globals: {sorted(unexpected)}")
    torch.set_num_threads(1)
    torch.set_num_interop_threads(1)
    with torch.serialization.safe_globals(allowed):
        saved = torch.load(checkpoint, map_location="cpu", weights_only=True)
    model = saved["model"].float().eval()
    if type(model) is not DetectionModel or type(model.model[-1]) is not Detect:
        raise ValueError("Expected the pinned YOLOv8 detection architecture.")
    head = model.model[-1]
    head.export = True
    head.format = "onnx"
    head.dynamic = False
    head.xyxy = False
    return model


def export(checkpoint, config, fixture_paths, output):
    metadata = inspect(checkpoint, config)
    import onnx
    import torch

    model = load_verified(checkpoint)
    if model.names != metadata["names"]:
        raise ValueError("Loaded model has a different class map.")
    output.mkdir(exist_ok=False)
    path = output / "damage.fp32.onnx"
    with torch.no_grad():
        example = torch.zeros(INPUT_SHAPE, dtype=torch.float32)
        if tuple(model(example).shape) != OUTPUT_SHAPE:
            raise ValueError("Unexpected PyTorch output dimensions.")
        torch.onnx.export(model, (example,), str(path), input_names=["images"],
                          output_names=["predictions"], opset_version=17, dynamo=False,
                          external_data=False)
    onnx.checker.check_model(str(path))
    session = open_onnx(path)
    results = []
    for fixture in fixture_paths:
        tensor, geometry = preprocess(fixture)
        with torch.inference_mode():
            expected = model(torch.from_numpy(tensor)).numpy()
        actual, = session.run(["predictions"], {"images": tensor})
        reference_boxes, onnx_boxes = decode(expected, geometry), decode(actual, geometry)
        boxes_match = (
            len(reference_boxes) == len(onnx_boxes) and all(
                left["class_id"] == right["class_id"] and
                abs(left["score"] - right["score"]) <= 0.001 and
                np.allclose(left["xyxy"], right["xyxy"], rtol=0, atol=1.0)
                for left, right in zip(reference_boxes, onnx_boxes)
            )
        )
        results.append({
            "fixture": fixture.name, "max_abs_raw_delta": float(np.max(np.abs(expected - actual))),
            "raw_allclose": bool(np.allclose(expected, actual, atol=0.001, rtol=0.0001)),
            "post_nms_match": boxes_match, "pytorch": reference_boxes, "onnx": onnx_boxes,
        })
    report = {"graph_bytes": path.stat().st_size, "opset": 17, "input_shape": INPUT_SHAPE,
              "output_shape": OUTPUT_SHAPE, "parameters": sum(p.numel() for p in model.parameters()),
              "class_names": model.names, "fixtures": results}
    (output / "parity.json").write_text(json.dumps(report, indent=2), encoding="utf-8")
    if not all(row["raw_allclose"] and row["post_nms_match"] for row in results):
        raise SystemExit("Prediction parity failed. Review parity.json before using this export.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("fixtures", nargs="+", type=Path)
    args = parser.parse_args()
    export(args.checkpoint, args.config, args.fixtures, args.output)
