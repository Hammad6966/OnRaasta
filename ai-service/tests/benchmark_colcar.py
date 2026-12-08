"""Measure actual ColCar API requests. Run each configuration in a fresh process."""

import argparse
import json
import os
import statistics
import time

import psutil
from test_image_diagnosis import MODELS_DIR, FIXTURES, local_client, photos

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--models", choices=("tyre", "car", "tyre,car"), required=True)
parser.add_argument("--nlp", action="store_true")
parser.add_argument("--iterations", default=24, type=int)
args = parser.parse_args()
os.environ.update(ONRAASTA_IMAGE_MODELS=args.models, ONRAASTA_IMAGE_MODEL_DIR=str(MODELS_DIR),
                  ONRAASTA_IMAGE_THREADS="1", ONRAASTA_DIAGNOSIS_THREADS="1")
if not args.nlp:
    os.environ["ONRAASTA_DIAGNOSIS_MODEL_DIR"] = "missing-benchmark-model"
process = psutil.Process()
start = time.perf_counter()
with local_client() as client:
    if args.nlp:
        client.headers["X-Internal-API-Key"] = os.environ["INTERNAL_API_KEY"]
    startup_ms = (time.perf_counter() - start) * 1000
    assert client.get("/diagnose/image/status").json()["models"] == args.models.split(",")
    assert (client.get("/ready").status_code == 200) == args.nlp
    payloads = {p.name: photos(p.name) for p in sorted(FIXTURES.glob("*")) if p.suffix in (".jpg", ".png")}
    samples = {}
    for name, payload in payloads.items():
        response = client.post("/diagnose/image", files=payload)
        response.raise_for_status()
        result = response.json()
        for row in result["detections"]:
            row["confidence"] = round(row["confidence"], 5)
            row["bbox"] = [round(value, 1) for value in row["bbox"]]
        samples[name] = result
    durations = []
    for index in range(args.iterations):
        start = time.perf_counter()
        client.post("/diagnose/image", files=list(payloads.values())[index % len(payloads)]).raise_for_status()
        durations.append((time.perf_counter() - start) * 1000)
        if args.nlp:
            client.post("/diagnose/text", json={"text": "My tyre has gone flat."}).raise_for_status()
    memory = process.memory_info()
    print(json.dumps({"models": args.models, "nlp": args.nlp, "startup_ms": startup_ms,
                      "image_p50_ms": statistics.median(durations),
                      "image_p95_ms": sorted(durations)[(95 * len(durations) + 99) // 100 - 1],
                      "rss_bytes": memory.rss, "peak_working_set_bytes": getattr(memory, "peak_wset", None),
                      "iterations": args.iterations, "samples": samples}))
