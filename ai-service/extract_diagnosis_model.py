"""Stream allowlisted artifacts from the trusted Kaggle ZIP into a new directory."""

import argparse
import shutil
import tempfile
from pathlib import Path
from zipfile import ZipFile

from model_artifacts import DEFAULT_DIR, MODEL_FILES

MAX_BYTES = {
    "labels.json": 8192, "metadata.json": 65536, "tokenizer.json": 8 * 1024**2,
    "model.onnx": 600 * 1024**2, "model.int8.onnx": 175 * 1024**2,
}


def extract(archive: Path, output: Path, variant: str):
    output = output.resolve()
    names = ["labels.json", "metadata.json", "tokenizer.json"]
    names.extend(MODEL_FILES.values() if variant == "both" else [MODEL_FILES[variant]])
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists():
        raise FileExistsError(f"Choose a new destination. Already exists: {output}")
    with ZipFile(archive) as source:
        members = {}
        for entry in source.infolist():
            name = entry.filename.removeprefix("onnx/")
            if entry.filename != f"onnx/{name}" or name not in names:
                continue
            if name in members or not 0 < entry.file_size <= MAX_BYTES[name]:
                raise ValueError(f"Invalid or duplicate archive member: {name}")
            members[name] = entry
        if missing := set(names) - members.keys():
            raise ValueError(f"Missing archive artifacts: {', '.join(sorted(missing))}")
        with tempfile.TemporaryDirectory(dir=output.parent, prefix=".diagnosis-") as staging:
            package = Path(staging) / "package"
            package.mkdir()
            for name in names:
                with source.open(members[name]) as reader, (package / name).open("xb") as writer:
                    shutil.copyfileobj(reader, writer, length=1024**2)
            package.rename(output)
    return output


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--output", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--variant", choices=["both", *MODEL_FILES], default="both")
    args = parser.parse_args()
    print(extract(args.archive, args.output, args.variant))
