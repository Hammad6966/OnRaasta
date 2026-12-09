import asyncio
import json
import os
import secrets
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import AsyncMock, patch
from zipfile import ZipFile

from fastapi.testclient import TestClient

from diagnosis_model import (DEFAULT_DIR, LABELS, MODEL_FILES, DiagnosisRuntime,
                             ModelBusy, probabilities, select_fault)
from extract_diagnosis_model import extract
from main import app

SAMPLES = {
    "english": "The air pressure is gone from my front tyre after I drove over a nail.",
    "urdu": "گاڑی میں پٹرول موجود ہے مگر فیول پمپ سے آواز آ رہی ہے اور انجن کو پٹرول نہیں مل رہا۔",
    "roman_urdu": "pedal zor se dabaya lekin brake pakri nahi aur gari rukne mein bohat der lagi",
    "mixed": "Dashboard faint hai, jump leads se start ho gayi magar apni battery pe crank nahi hoti.",
    "unrelated": "Can I update the address on my service receipt?",
    "ambiguous": "It makes a noise sometimes. I haven't noticed anything else.",
}
LOW_SCORE_URDU = "گاڑی چل جاتی ہے مگر ہیڈ لائٹس اور ڈیش کی روشنی ایک ساتھ جھپکنے لگتی ہیں۔"


class DiagnosisRuntimeTests(unittest.TestCase):
    def setUp(self):
        key = secrets.token_hex(32)
        env = patch.dict(os.environ, {"INTERNAL_API_KEY": key})
        env.start()
        self.addCleanup(env.stop)
        self.headers = {"X-Internal-API-Key": key}

    def test_labels_and_sds_boundary(self):
        cost_ranges = json.loads((DEFAULT_DIR.parent / "data" / "cost_ranges.json").read_text())
        self.assertEqual(tuple(cost_ranges), LABELS)
        for index, label in enumerate(LABELS):
            self.assertEqual(select_fault(index, 0.65), label)
            self.assertEqual(select_fault(index, 0.649999), "unknown")
        self.assertEqual(select_fault(11, 0.99), "unknown")
        scores = probabilities([1000.0, *([999.0] * 11)])
        self.assertAlmostEqual(sum(scores), 1.0)
        self.assertGreater(scores[0], scores[1])
        with self.assertRaises(ValueError):
            probabilities([float("nan")] * 12)

    def test_bad_requests_and_missing_model(self):
        with tempfile.TemporaryDirectory() as missing, patch.dict(os.environ, {
            "ONRAASTA_DIAGNOSIS_MODEL_DIR": missing, "ONRAASTA_DIAGNOSIS_VARIANT": "int8",
        }), self.assertLogs("diagnosis_model", level="ERROR"), TestClient(app, headers=self.headers) as client:
            self.assertEqual(client.get("/health").json(), {"status": "ok"})
            self.assertEqual(client.get("/ready").status_code, 503)
            self.assertEqual(client.post("/diagnose/text", json={"text": "Battery dead"}).status_code, 503)
            self.assertEqual(client.post("/recommend", json={
                "job": {"jobId": "a" * 24, "location": {"lat": 31, "lng": 74}}, "mechanics": [],
            }).status_code, 200)
            for payload in ({}, {"text": 123}, {"text": "  "}, {"text": "a" * 2001}, ["text"]):
                self.assertEqual(client.post("/diagnose/text", json=payload).status_code, 422)
            for raw in ("{broken", '{"text":"\\ud800"}'):
                self.assertEqual(client.post("/diagnose/text", content=raw).status_code, 422)
            self.assertEqual(client.post("/diagnose/text", content=b"a" * 32769).status_code, 413)

    def test_inference_failure_is_explicit(self):
        error = AsyncMock(side_effect=RuntimeError("sensitive details"))
        with patch.object(DiagnosisRuntime, "load", new_callable=AsyncMock), \
                patch.object(DiagnosisRuntime, "predict", error), \
                self.assertLogs("routers.diagnose", level="ERROR") as logs, TestClient(app, headers=self.headers) as client:
            result = client.post("/diagnose/text", json={"text": "Check engine"})
            self.assertEqual(result.status_code, 503)
            self.assertEqual(result.json(), {"detail": "Text diagnosis inference failed"})
            self.assertNotIn("sensitive details", str(logs.output))

    def test_same_size_corruption_prevents_readiness(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            manifest = directory / "manifest.json"
            manifest.write_text(json.dumps({MODEL_FILES["int8"]: [1, "0" * 64]}), encoding="utf-8")
            (directory / MODEL_FILES["int8"]).write_bytes(b"X")
            with patch("model_artifacts.MANIFEST", manifest), patch.dict(os.environ, {
                "ONRAASTA_DIAGNOSIS_MODEL_DIR": temporary, "ONRAASTA_DIAGNOSIS_VARIANT": "int8",
            }), self.assertLogs("diagnosis_model", level="ERROR") as logs, TestClient(app, headers=self.headers) as client:
                self.assertEqual(client.get("/ready").status_code, 503)
                self.assertEqual(client.post("/diagnose/text", json={"text": "Tyre flat"}).status_code, 503)
                self.assertIn("SHA-256 mismatch", str(logs.output))
                self.assertNotIn(temporary, str(logs.output))

    def test_concurrency_rejects_overflow_and_holds_slot_after_cancellation(self):
        started, unblock, finished = threading.Event(), threading.Event(), threading.Event()

        class BlockingClassifier:
            def predict(self, text):
                started.set()
                if not unblock.wait(5):
                    raise TimeoutError
                finished.set()
                return "unknown", 0.3

        async def exercise():
            import anyio
            runtime = DiagnosisRuntime()
            runtime.classifier = BlockingClassifier()
            runtime.slots = anyio.Semaphore(1)
            first = asyncio.create_task(runtime.predict("First"))
            try:
                self.assertTrue(await asyncio.to_thread(started.wait, 5))
                with self.assertRaises(ModelBusy):
                    await runtime.predict("Second")
                first.cancel()
                with self.assertRaises(asyncio.CancelledError):
                    await first
                with self.assertRaises(ModelBusy):
                    await runtime.predict("After cancellation")
            finally:
                unblock.set()
                self.assertTrue(await asyncio.to_thread(finished.wait, 5))
            for _ in range(100):
                if runtime.slots.value:
                    break
                await asyncio.sleep(0.01)
            self.assertEqual(await runtime.predict("Third"), ("unknown", 0.3))

        asyncio.run(exercise())

    def test_extraction_ignores_unlisted_paths_and_existing_destination(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive = root / "archive.zip"
            with ZipFile(archive, "w") as zipped:
                for name in ["labels.json", "metadata.json", "tokenizer.json", MODEL_FILES["int8"]]:
                    zipped.writestr(f"onnx/{name}", b"test fixture")
                zipped.writestr("../escape", b"unlisted")
                zipped.writestr("model/model.safetensors", b"unlisted")
            output = extract(archive, root / "out", "int8")
            self.assertEqual(len(list(output.iterdir())), 4)
            self.assertFalse((root / "escape").exists())
            with self.assertRaises(FileExistsError):
                extract(archive, output, "int8")

    @unittest.skipUnless(os.getenv("ONRAASTA_TEST_REAL_MODELS") == "1", "Real model files are opt-in")
    def test_both_trained_variants_serve_multilingual_inference(self):
        for variant in MODEL_FILES:
            with self.subTest(variant=variant), patch.dict(os.environ, {
                "ONRAASTA_DIAGNOSIS_VARIANT": variant, "ONRAASTA_DIAGNOSIS_THREADS": "1",
                "ONRAASTA_DIAGNOSIS_CONCURRENCY": "1",
                "ONRAASTA_DIAGNOSIS_PROFILE": "",
            }), TestClient(app, headers=self.headers) as client:
                self.assertEqual(client.get("/ready").json(), {"status": "ready"})
                self.assertEqual(app.state.diagnosis.variant, variant)
                loaded = app.state.diagnosis.classifier
                self.assertEqual(loaded.session.get_providers(), ["CPUExecutionProvider"])
                self.assertEqual(loaded.profile, "low-memory" if variant == "int8" else "reference")
                session_options = loaded.session.get_session_options()
                self.assertEqual(session_options.enable_cpu_mem_arena, variant == "fp32")
                self.assertEqual(session_options.enable_mem_pattern, variant == "fp32")
                self.assertEqual(len(loaded.tokenizer.encode("engine " * 500).ids), 128)
                confidences = set()
                unknown_count = 0
                for language, sample in SAMPLES.items():
                    with self.subTest(language=language):
                        response = client.post("/diagnose/text", json={"text": sample})
                        self.assertEqual(response.status_code, 200)
                        result = response.json()
                        self.assertEqual(set(result), {"fault_class", "confidence", "cost_range", "skill_required"})
                        self.assertIn(result["fault_class"], LABELS)
                        self.assertTrue(0 < result["confidence"] < 1)
                        if result["fault_class"] != "unknown":
                            self.assertGreaterEqual(result["confidence"], 0.65)
                        else:
                            unknown_count += 1
                        costs = app.state.cost_ranges[result["fault_class"]]
                        self.assertEqual(result["cost_range"], costs.model_dump(exclude={"skill_required"}))
                        self.assertEqual(result["skill_required"], costs.skill_required)
                        confidences.add(result["confidence"])
                self.assertIs(loaded, app.state.diagnosis.classifier)
                self.assertGreater(len(confidences), 1)
                self.assertGreater(unknown_count, 0)
                self.assertLess(unknown_count, len(SAMPLES))
                if variant == "int8":
                    scores = loaded.scores(LOW_SCORE_URDU)
                    self.assertEqual(LABELS[max(range(len(scores)), key=scores.__getitem__)],
                                     "electrical_fault")
                    self.assertLess(max(scores), 0.65)
                    rejected = client.post("/diagnose/text", json={"text": LOW_SCORE_URDU}).json()
                    self.assertEqual(rejected["fault_class"], "unknown")
                    self.assertAlmostEqual(rejected["confidence"], max(scores))
