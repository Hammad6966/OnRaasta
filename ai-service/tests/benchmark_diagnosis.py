"""Benchmark real authenticated text requests in a fresh FastAPI process."""

import argparse
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import statistics
import threading
import time

import psutil
from fastapi.testclient import TestClient

from diagnosis_model import LABELS, select_fault
from main import app
from test_runtime import SAMPLES


def percentile95(values):
    return sorted(values)[(95 * len(values) + 99) // 100 - 1]


def held_out_predictions(classifier, paths):
    results = {}
    for path in paths:
        with path.open(encoding="utf-8") as stream:
            for row in map(json.loads, stream):
                scores = classifier.scores(row["text"])
                raw = max(range(len(scores)), key=scores.__getitem__)
                results[row["id"]] = [row["label"], row["split"], LABELS[raw],
                                      select_fault(raw, scores[raw]), scores]
    return results


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--iterations", type=int, default=100)
    parser.add_argument("--held-out", type=Path, nargs="+", default=[])
    parser.add_argument("--predictions", type=Path)
    args = parser.parse_args()
    if args.iterations < 1 or bool(args.held_out) != bool(args.predictions):
        parser.error("Use positive iterations, and provide both held-out files and predictions path or neither")

    process = psutil.Process()
    baseline = process.memory_info().rss
    started = time.perf_counter()
    with TestClient(app, headers={"X-Internal-API-Key": os.environ["INTERNAL_API_KEY"]}) as client:
        load_ms = (time.perf_counter() - started) * 1000
        readiness = client.get("/ready")
        readiness.raise_for_status()
        ready_rss = process.memory_info().rss

        def timed_request(sample):
            start = time.perf_counter()
            response = client.post("/diagnose/text", json={"text": sample})
            return response, (time.perf_counter() - start) * 1000

        samples = {}
        for language, sample in SAMPLES.items():
            response, _ = timed_request(sample)
            response.raise_for_status()
            result = response.json()
            samples[language] = [result["fault_class"], result["confidence"]]

        ready_runtime = app.state.diagnosis
        normal = list(SAMPLES.values())
        long_text = "engine " * 140
        durations, long_durations = [], []
        warm_rss = process.memory_info().rss
        for index in range(args.iterations):
            response, elapsed = timed_request(normal[index % len(normal)])
            response.raise_for_status()
            durations.append(elapsed)
            if index % 10 == 0:
                response, elapsed = timed_request(long_text)
                response.raise_for_status()
                long_durations.append(elapsed)

        barrier = threading.Barrier(8)

        def burst_request():
            barrier.wait(timeout=10)
            return timed_request(long_text)

        with ThreadPoolExecutor(max_workers=8) as pool:
            futures = [pool.submit(burst_request) for _ in range(8)]
            burst = [future.result(timeout=30) for future in futures]
        recovery, _ = timed_request(normal[0])
        memory = process.memory_info()
        print(json.dumps({
            "profile": ready_runtime.classifier.profile, "variant": ready_runtime.variant,
            "threads": int(os.getenv("ONRAASTA_DIAGNOSIS_THREADS", "1")),
            "startup_ms": load_ms, "model_init_ms": ready_runtime.initialization_ms,
            "p50_ms": statistics.median(durations), "p95_ms": percentile95(durations),
            "long_p50_ms": statistics.median(long_durations), "long_p95_ms": percentile95(long_durations),
            "baseline_rss_bytes": baseline, "ready_rss_bytes": ready_rss, "warm_rss_bytes": warm_rss,
            "final_rss_bytes": memory.rss, "warm_to_final_bytes": memory.rss - warm_rss,
            "peak_working_set_bytes": getattr(memory, "peak_wset", None),
            "burst_status": dict(Counter(response.status_code for response, _ in burst)),
            "burst_max_ms": max(elapsed for _, elapsed in burst), "recovery_status": recovery.status_code,
            "samples": samples,
        }))
        recovery.raise_for_status()
        if args.predictions:
            rows = held_out_predictions(ready_runtime.classifier, args.held_out)
            args.predictions.write_text(json.dumps(rows), encoding="utf-8")
            print(f"Saved {len(rows)} held-out predictions")


if __name__ == "__main__":
    main()
