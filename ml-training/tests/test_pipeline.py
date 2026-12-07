import contextlib
import csv
import io
import json
import sys
import tempfile
import unittest
from collections import Counter
from pathlib import Path

TRAINING = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TRAINING))

from config import LABELS, LABEL_TO_ID, UNKNOWN
from evaluate import accepts, threshold_metrics
from prepare_dataset import build_rows, near_duplicates, normalize, prepare, read_split, validate_rows


class DatasetTests(unittest.TestCase):
    def test_saved_draft_matches_regeneration(self):
        with contextlib.redirect_stdout(io.StringIO()):
            manifest = prepare(TRAINING / "data" / "draft", check=True)
        self.assertEqual([manifest["splits"][split]["rows"] for split in
                          ("train", "validation", "test", "challenge")], [4800, 600, 600, 56])
        self.assertEqual(manifest["near_duplicate_candidates"], [])
        self.assertEqual(manifest["splits"]["challenge"]["by_kind"], {"known": 44, "ambiguous": 6, "ood": 6})

    def test_classes_match_production_cost_map_and_each_totals_500(self):
        cost_map = json.loads((TRAINING.parent / "ai-service" / "data" / "cost_ranges.json").read_text())
        self.assertEqual(tuple(cost_map), LABELS)
        rows, _ = build_rows()
        development = [row for split in ("train", "validation", "test") for row in rows[split]]
        self.assertEqual(Counter(row["label"] for row in development), {label: 500 for label in LABELS})
        self.assertEqual(Counter(row["language"] for row in development),
                         {"en": 1500, "roman_ur": 1500, "ur": 1500, "mixed": 1500})

    def test_normalized_duplicates_and_group_leakage_fail(self):
        self.assertEqual(normalize("ABC، پيچ"), normalize("abc پیچ"))
        rows, _ = build_rows()
        rows["test"][0]["text"] = rows["train"][0]["text"].upper() + "!"
        with self.assertRaisesRegex(ValueError, "Normalized duplicate"):
            validate_rows(rows)
        rows, _ = build_rows()
        rows["test"][0]["group_id"] = rows["train"][0]["group_id"]
        with self.assertRaisesRegex(ValueError, "Scenario group crosses"):
            validate_rows(rows)

    def test_near_duplicate_audit_reports_cross_split_candidate(self):
        hits = near_duplicates([
            ("train", "a", "the manual gear stick repeatedly jumps out of second"),
            ("challenge", "b", "the manual gear stick repeatedly jumps out of seconds"),
        ])
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0]["right_split"], "challenge")

    def test_modified_dataset_fails_hash_check(self):
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory)
            with contextlib.redirect_stdout(io.StringIO()):
                prepare(output)
            self.assertEqual(len(read_split(output, "test")), 600)
            path = output / "test.jsonl"
            path.write_bytes(path.read_bytes() + b" ")
            with self.assertRaisesRegex(ValueError, "Hash mismatch"):
                read_split(output, "test")

    def test_challenge_is_separately_authored(self):
        with (TRAINING / "data" / "challenge.tsv").open(encoding="utf-8", newline="") as source:
            references = list(csv.DictReader(source, delimiter="\t"))
        saved = read_split(TRAINING / "data" / "draft", "challenge")
        self.assertEqual([row["text"] for row in saved], [row["text"] for row in references])


class PolicyTests(unittest.TestCase):
    def test_sds_boundary_and_learned_unknown(self):
        known, unknown = LABEL_TO_ID["flat_tire"], LABEL_TO_ID[UNKNOWN]
        self.assertTrue(accepts(known, 0.65))
        self.assertFalse(accepts(known, 0.6499))
        self.assertFalse(accepts(unknown, 0.99))
        rows = [
            {"label": "flat_tire", "kind": "known"}, {"label": "flat_tire", "kind": "known"},
            {"label": UNKNOWN, "kind": "ood"}, {"label": UNKNOWN, "kind": "ambiguous"},
        ]
        result = threshold_metrics(rows, [known, known, unknown, unknown],
                                   [known, known, known, unknown], [0.65, 0.64, 0.70, 0.99])
        self.assertEqual(result["coverage"], 0.5)
        self.assertEqual(result["accepted_accuracy"], 0.5)
        self.assertEqual(result["negative_rejection_rate"], 0.5)
        self.assertEqual(result["negative_kinds"]["ood"]["false_accept_rate"], 1.0)
        self.assertEqual(result["negative_kinds"]["ambiguous"]["false_accept_rate"], 0.0)
