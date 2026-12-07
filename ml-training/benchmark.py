"""Measure one ONNX variant in a fresh process using a held-out CPU workload."""

import argparse
import math
import platform
import statistics
import threading
import time
from pathlib import Path

from config import ROOT
from cpu_inference import CpuClassifier
from evaluate import write_json
from prepare_dataset import read_split


def run(model, dataset, *, iterations=100, threads=1):
    import onnxruntime as ort
    import psutil

    if iterations < 1 or threads < 1:
        raise ValueError("Iterations and threads must be positive.")
    samples = read_split(dataset, "challenge")
    process = psutil.Process()
    baseline = process.memory_info().rss
    peak = baseline
    stop = threading.Event()

    def sample_memory():
        nonlocal peak
        while not stop.is_set():
            peak = max(peak, process.memory_info().rss)
            stop.wait(0.01)

    monitor = threading.Thread(target=sample_memory, daemon=True)
    monitor.start()
    try:
        started = time.perf_counter()
        classifier = CpuClassifier(model, threads=threads)
        load_ms = (time.perf_counter() - started) * 1000
        for sample in samples[:10]:
            classifier.predict([sample["text"]])
        latencies = []
        for index in range(iterations):
            text = samples[index % len(samples)]["text"]
            started = time.perf_counter()
            classifier.predict([text])
            latencies.append((time.perf_counter() - started) * 1000)
        steady = process.memory_info().rss
    finally:
        stop.set()
        monitor.join()
    supporting_files = [
        file for file in model.parent.iterdir()
        if file.is_file() and file.name not in {"parity.json"}
        and not (".onnx" in file.name and file != model and not file.name.startswith(model.name + "."))
    ]
    memory = process.memory_info()
    return {
        "model": model.name, "model_file_bytes": model.stat().st_size,
        "package_bytes": sum(file.stat().st_size for file in supporting_files),
        "iterations": iterations, "warmup_requests": 10, "batch_size": 1, "threads": threads,
        "session_and_tokenizer_load_ms": load_ms, "end_to_end_p50_ms": statistics.median(latencies),
        "end_to_end_p95_ms": sorted(latencies)[math.ceil(iterations * 0.95) - 1],
        "baseline_rss_bytes": baseline, "steady_rss_bytes": steady,
        "sampled_peak_rss_bytes": max(peak, steady), "sampling_interval_ms": 10,
        "os_peak_working_set_bytes": getattr(memory, "peak_wset", None),
        "platform": platform.platform(), "processor": platform.processor(),
        "logical_cpu_count": psutil.cpu_count(), "onnxruntime": ort.__version__,
        "workload": "Batch-one tokenizer, ORT CPU inference, softmax and rejection on challenge texts.",
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--dataset", type=Path, default=ROOT / "data" / "draft")
    parser.add_argument("--iterations", type=int, default=100)
    parser.add_argument("--threads", type=int, default=1)
    args = parser.parse_args()
    report = run(args.model.resolve(), args.dataset, iterations=args.iterations, threads=args.threads)
    write_json(args.output, report)
    print(args.output)
