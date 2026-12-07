import tempfile
import unittest
from pathlib import Path

import numpy as np
from PIL import Image

from detector import INPUT_SHAPE, OUTPUT_SHAPE, decode, preprocess
from inspect_checkpoint import inspect

HERE = Path(__file__).resolve().parent


class EvaluationTests(unittest.TestCase):
    def test_pinned_checkpoint_metadata_without_unpickling(self):
        metadata = inspect(HERE / "best.pt", HERE / "training_config.json")
        self.assertEqual(metadata["checkpoint_bytes"], 6_234_410)
        self.assertEqual(metadata["architecture"]["base"], "yolov8n.pt")
        self.assertEqual(metadata["training"]["imgsz"], 640)
        self.assertEqual(metadata["names"][9], "tire flat")
        self.assertAlmostEqual(metadata["embedded_metrics"]["metrics/mAP50(B)"], 0.58086)
        with self.assertRaisesRegex(ValueError, "pinned checkpoint"):
            inspect(HERE / "training_config.json", HERE / "training_config.json")

    def test_letterboxing_and_normalization(self):
        with tempfile.TemporaryDirectory() as staging:
            path = Path(staging) / "test.png"
            Image.new("RGB", (1000, 500), (255, 0, 0)).save(path)
            tensor, geometry = preprocess(path)
        self.assertEqual(tensor.shape, INPUT_SHAPE)
        self.assertEqual(tensor.dtype, np.float32)
        self.assertEqual(geometry, (1000, 500, 0.64, 0, 160))
        np.testing.assert_allclose(tensor[0, :, 0, 0], [114 / 255] * 3)
        np.testing.assert_allclose(tensor[0, :, 160, 0], [1, 0, 0])

    def test_confidence_class_aware_nms_and_coordinate_restoration(self):
        output = np.zeros(OUTPUT_SHAPE, dtype=np.float32)
        output[0, :4, :4] = np.array([[320, 320, 128, 64]] * 4).T
        output[0, 13, :2] = [0.9, 0.8]
        output[0, 6, 2] = 0.7
        output[0, 7, 3] = 0.249
        detections = decode(output, (1000, 500, 0.64, 0, 160))
        self.assertEqual([box["class_id"] for box in detections], [9, 2])
        np.testing.assert_allclose(detections[0]["xyxy"], [400, 200, 600, 300])

    def test_invalid_outputs_are_rejected(self):
        geometry = (640, 640, 1.0, 0, 0)
        with self.assertRaisesRegex(ValueError, "Unexpected"):
            decode(np.zeros((1, 15, 8400), dtype=np.float32), geometry)
        output = np.zeros(OUTPUT_SHAPE, dtype=np.float32)
        output[0, 4, 0] = 1.5
        with self.assertRaisesRegex(ValueError, "post-sigmoid"):
            decode(output, geometry)
