"""Run with PYTHONPATH=ai-service. Requires httpx and psutil."""

import json
import os
import statistics
import time

import psutil
from fastapi.testclient import TestClient

from main import app
from test_runtime import SAMPLES

process = psutil.Process()
baseline = process.memory_info().rss
started = time.perf_counter()
with TestClient(app) as client:
    client.headers["X-Internal-API-Key"] = os.environ["INTERNAL_API_KEY"]
    load_ms = (time.perf_counter() - started) * 1000
    readiness = client.get("/ready")
    readiness.raise_for_status()
    samples = list(SAMPLES.values())
    results = {}
    for language, sample in SAMPLES.items():
        response = client.post("/diagnose/text", json={"text": sample})
        response.raise_for_status()
        result = response.json()
        scores = app.state.diagnosis.classifier.scores(sample)
        results[language] = {
            "fault_class": result["fault_class"], "confidence": result["confidence"],
            "raw_id": max(range(len(scores)), key=scores.__getitem__),
        }
    durations = []
    for index in range(100):
        start = time.perf_counter()
        client.post("/diagnose/text", json={"text": samples[index % len(samples)]}).raise_for_status()
        durations.append((time.perf_counter() - start) * 1000)
    memory = process.memory_info()
    print(json.dumps({
        "ready": readiness.json(), "threads": int(os.getenv("ONRAASTA_DIAGNOSIS_THREADS", "1")),
        "startup_ms": load_ms, "p50_ms": statistics.median(durations),
        "p95_ms": sorted(durations)[94], "baseline_rss_bytes": baseline,
        "steady_rss_bytes": memory.rss, "peak_working_set_bytes": getattr(memory, "peak_wset", None),
        "samples": results,
    }, indent=2))
