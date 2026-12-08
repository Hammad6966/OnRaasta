import unittest
import os
import secrets
from pathlib import Path
from unittest.mock import patch
import json

from fastapi.testclient import TestClient
from pydantic import ValidationError

from main import app
from diagnosis_model import DiagnosisRuntime, LABELS
from routers.estimate import CatalogEntry


class EstimateTests(unittest.TestCase):
    def test_every_known_fault_and_unknown(self):
        catalog = json.loads((Path(__file__).parents[1] / "data" / "cost_ranges.json").read_text())
        key = secrets.token_hex(32)
        with patch.dict(os.environ, {"INTERNAL_API_KEY": key}), patch.object(DiagnosisRuntime, "load"), \
                TestClient(app, headers={"X-Internal-API-Key": key}) as client:
            for fault in LABELS[:-1]:
                with self.subTest(fault=fault):
                    response = client.get("/estimate", params={"fault_class": fault})
                    self.assertEqual(response.status_code, 200, response.text)
                    data = response.json()
                    self.assertEqual(data["currency"], "PKR")
                    self.assertEqual(data["vehicle_scope"], "generic")
                    self.assertTrue(data["indicative"])
                    self.assertEqual(data["cost_range"], {key: catalog[fault][key]
                                                         for key in ("min_pkr", "max_pkr")})
                    self.assertLessEqual(data["cost_range"]["min_pkr"], data["cost_range"]["max_pkr"])
            for fault in ["unknown", "unsupported", "  "]:
                data = client.get("/estimate", params={"fault_class": fault}).json()
                self.assertEqual(data["fault_class"], "unknown")
                self.assertIsNone(data["cost_range"])
            self.assertEqual(client.get("/estimate").status_code, 422)
            self.assertEqual(client.get("/estimate", params={"fault_class": "x" * 65}).status_code, 422)

    def test_invalid_catalog_values_fail_validation(self):
        for minimum, maximum in [(2000, 1000), (-1, 100), ("5", 10)]:
            with self.subTest(minimum=minimum, maximum=maximum), self.assertRaises(ValidationError):
                CatalogEntry(min_pkr=minimum, max_pkr=maximum, skill_required="General Mechanic")
