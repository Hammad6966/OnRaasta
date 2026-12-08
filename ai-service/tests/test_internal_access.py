import os
import secrets
import unittest
from unittest.mock import patch

from fastapi.testclient import TestClient

from diagnosis_model import DiagnosisRuntime
from main import app


class InternalAccessTests(unittest.TestCase):
    def test_endpoints_require_one_valid_service_key_and_fail_closed_without_it(self):
        key = secrets.token_hex(32)
        valid = {"X-Internal-API-Key": key}
        wrong = {"X-Internal-API-Key": secrets.token_hex(32)}
        duplicate = [("X-Internal-API-Key", key), ("X-Internal-API-Key", key)]
        with (
            patch.dict(os.environ, {"INTERNAL_API_KEY": key}),
            patch.object(DiagnosisRuntime, "load"),
            patch.object(DiagnosisRuntime, "predict", return_value=("unknown", 0.4)),
            TestClient(app) as client,
        ):
            requests = (
                ("POST", "/diagnose/text", {"json": {"text": "Battery dead"}}),
                ("GET", "/estimate?fault_class=dead_battery", {}),
                ("POST", "/recommend", {"json": {"job": {"jobId": "a" * 24,
                    "location": {"lat": 31, "lng": 74}}, "mechanics": []}}),
            )
            for method, path, kwargs in requests:
                with self.subTest(path=path):
                    for headers in ({}, wrong, duplicate):
                        self.assertEqual(client.request(method, path, headers=headers, **kwargs).status_code, 401)
                    self.assertEqual(client.request(method, path, headers=valid, **kwargs).status_code, 200)
                    with patch.dict(os.environ, {"INTERNAL_API_KEY": ""}):
                        self.assertEqual(client.request(method, path, headers=valid, **kwargs).status_code, 503)

            self.assertEqual(client.post("/recommend", content=b"x" * 262145).status_code, 401)
            self.assertEqual(client.post("/recommend", headers=valid, content=b"x" * 262145).status_code, 413)
            self.assertEqual(client.get("/health").json(), {"status": "ok"})
            self.assertEqual(client.get("/ready").json(), {"status": "unavailable"})
