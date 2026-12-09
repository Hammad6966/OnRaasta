"""Verify the released NLP files with bounded memory before loading ONNX."""

import argparse
import hashlib
import json
from pathlib import Path

MODEL_FILES = {"int8": "model.int8.onnx", "fp32": "model.onnx"}
SERVICE_DIR = Path(__file__).resolve().parent
DEFAULT_DIR = SERVICE_DIR / "model-artifacts"
MANIFEST = SERVICE_DIR / "data" / "diagnosis_artifacts.json"


class ArtifactError(Exception):
    """An error safe to log without exposing the artifact directory."""


def verify_artifacts(directory: Path, variant: str) -> Path:
    manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))
    for name in (MODEL_FILES[variant], "labels.json", "metadata.json", "tokenizer.json"):
        path = directory / name
        size, expected = manifest[name]
        try:
            if not path.is_file():
                raise ArtifactError(f"Missing {name}")
            if path.stat().st_size != size:
                raise ArtifactError(f"Unexpected size for {name}")
            with path.open("rb") as artifact:
                actual = hashlib.file_digest(artifact, "sha256").hexdigest()
        except OSError as error:
            raise ArtifactError(f"Unable to read {name}") from error
        if actual != expected:
            raise ArtifactError(f"SHA-256 mismatch for {name}")
    return directory / MODEL_FILES[variant]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--variant", choices=MODEL_FILES, default="int8")
    args = parser.parse_args()
    try:
        verify_artifacts(args.directory, args.variant)
    except ArtifactError as error:
        parser.exit(1, f"{error}\n")
    print(f"Verified {args.variant} diagnosis artifacts")
