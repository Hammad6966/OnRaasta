import os
import unittest
from io import BytesIO
from pathlib import Path
from unittest.mock import patch

import numpy as np
from fastapi.testclient import TestClient
from PIL import Image

from image_diagnosis import MODELS, MAX_FILE_BYTES, decode, prepare_photo
from main import app

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = ROOT / "ml-training" / "image-model" / "fixtures"
MODELS_DIR = FIXTURES.parent / "colcar"


def loopback(application):
    async def forwarded(scope, receive, send):
        if scope["type"] == "http":
            scope = {**scope, "client": ("127.0.0.1", 9080)}
        await application(scope, receive, send)
    return forwarded


def photos(*names):
    return [("images", (name, (FIXTURES / name).read_bytes(), "application/octet-stream"))
            for name in names]


def local_client():
    return TestClient(loopback(app), base_url="http://127.0.0.1")


class ImageTests(unittest.TestCase):
    def test_decoder_uses_verified_columns_and_restores_box_coordinates(self):
        buffer = BytesIO()
        Image.new("RGB", (1000, 500), (255, 0, 0)).save(buffer, format="PNG")
        tensor, geometry = prepare_photo(buffer.getvalue())
        self.assertEqual(tensor.shape, (1, 3, 640, 640))
        self.assertEqual(geometry, (1000, 500, 0.64, 0, 160))
        output = np.zeros((1, 42, 8400), dtype=np.float32)
        output[0, :4, :3] = np.asarray([[320, 320, 128, 64]] * 3).T
        output[0, 9, :3] = [0.84, 0.78, 0.49]
        output[0, 10:, :3] = 9  # Segmentation coefficients are not class scores.
        result, = decode(output, MODELS["car"], geometry, 0.50)
        self.assertEqual(result["class"], "tire_flat")
        np.testing.assert_allclose(result["bbox"], [400, 200, 600, 300])

    def test_non_local_and_disabled_model_are_explicit(self):
        with patch.dict(os.environ, {"ONRAASTA_IMAGE_MODELS": "", "ONRAASTA_DIAGNOSIS_MODEL_DIR": "missing"}):
            with TestClient(app) as client:
                self.assertEqual(client.get("/diagnose/image/status").status_code, 403)
            with local_client() as client:
                self.assertFalse(client.get("/diagnose/image/status").json()["available"])
                self.assertEqual(client.post("/diagnose/image").status_code, 503)
                self.assertEqual(client.get("/diagnose/image/status", headers={"Forwarded": "for=1.1.1.1"}).status_code, 403)
                self.assertEqual(client.get("/diagnose/image/status", headers={"Origin": "https://example.test"}).status_code, 403)
                self.assertEqual(client.get("/diagnose/image/status", headers={"Host": "example.test"}).status_code, 403)

    def test_missing_files_preserve_liveness(self):
        with patch.dict(os.environ, {"ONRAASTA_IMAGE_MODELS": "tyre", "ONRAASTA_IMAGE_TYRE_PATH": "missing.onnx"}):
            with local_client() as client:
                self.assertEqual(client.get("/health").status_code, 200)
                self.assertFalse(client.get("/diagnose/image/status").json()["available"])

    @unittest.skipUnless(os.getenv("ONRAASTA_TEST_REAL_IMAGES") == "1", "Verified local models are opt-in")
    def test_real_models_multi_image_negative_and_error_paths(self):
        with patch.dict(os.environ, {
            "ONRAASTA_IMAGE_MODELS": "tyre,car", "ONRAASTA_IMAGE_MODEL_DIR": str(MODELS_DIR),
        }), local_client() as client:
            self.assertEqual(client.get("/diagnose/image/status").json()["models"], ["tyre", "car"])
            tyre, _ = app.state.image_diagnosis.detectors["tyre"]
            with patch.object(tyre, "detect", wraps=tyre.detect) as tyre_calls:
                result = client.post("/diagnose/image", files=photos("flat-tyre.jpg", "body-damage.jpg", "broken-glass.jpg"))
                self.assertEqual(tyre_calls.call_count, 3)
            self.assertEqual(result.status_code, 200, result.text)
            result = result.json()
            self.assertEqual(result["source"], "colcar-onnx")
            self.assertEqual(result["combined_fault_class"], "flat_tire")
            self.assertTrue(any(row["model"] == "car" and row["class"] == "tire_flat" and
                                row["image_index"] == 0 for row in result["detections"]))
            self.assertIn("car", {row["model"] for row in result["detections"]})
            self.assertTrue(all(row["confidence"] >= .50 and 0 <= row["image_index"] <= 2 and
                                0 <= row["bbox"][0] < row["bbox"][2] and 0 <= row["bbox"][1] < row["bbox"][3]
                                for row in result["detections"]))
            negative = client.post("/diagnose/image", files=photos("car-negative.jpg", "unrelated-negative.png"))
            self.assertEqual(negative.json()["combined_fault_class"], "unknown")
            self.assertEqual(client.post("/diagnose/image", files=photos(*(["flat-tyre.jpg"] * 4))).status_code, 422)
            self.assertEqual(client.post("/diagnose/image", files={"images": ("broken.jpg", b"invalid")}).status_code, 422)
            self.assertEqual(client.post("/diagnose/image", files={"images": ("oversize.jpg", b"x" * (MAX_FILE_BYTES + 1))}).status_code, 413)
            self.assertEqual(client.post("/diagnose/image", files={"images": ("oversize.jpg", b"x" * (4 * MAX_FILE_BYTES))}).status_code, 413)
            buffer = BytesIO()
            Image.new("RGB", (20, 40)).save(buffer, format="PNG")
            self.assertEqual(client.post("/diagnose/image", files={"images": ("tiny.png", buffer.getvalue())}).status_code, 422)
            with patch.object(app.state.image_diagnosis, "predict", side_effect=RuntimeError("private")):
                self.assertEqual(client.post("/diagnose/image", files=photos("flat-tyre.jpg")).json(),
                                 {"detail": "Image diagnosis inference failed"})
