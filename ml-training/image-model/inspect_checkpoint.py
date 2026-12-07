"""Read literal metadata from this pinned PyTorch ZIP without unpickling it."""

import argparse
import hashlib
import json
import pickletools
from pathlib import Path
from zipfile import ZipFile

CHECKPOINT_SHA256 = "f1cff663ce47e1ac615da6f7a9b034a5ebbf7bedf75cf38f34d2c85fc6b761ce"
CONFIG_SHA256 = "6f8127c921af5065422e958e3df5be8ddace8f0e85b718ce82dc8a7ebca9c424"
MEMO_PUT = {"BINPUT", "LONG_BINPUT"}
LITERALS = {"BINUNICODE", "BININT", "BININT1", "BININT2", "BINFLOAT"}


def sha256(path):
    with path.open("rb") as source:
        return hashlib.file_digest(source, "sha256").hexdigest()


def inspect(checkpoint, config):
    hashes = sha256(checkpoint), sha256(config)
    if hashes != (CHECKPOINT_SHA256, CONFIG_SHA256):
        raise ValueError("The input does not match the pinned checkpoint and config hashes.")
    upstream = json.loads(config.read_text(encoding="utf-8"))
    with ZipFile(checkpoint) as archive:
        members = [item for item in archive.infolist() if item.filename.endswith("/data.pkl")]
        if len(members) != 1 or members[0].file_size > 1024**2:
            raise ValueError("Unexpected pickle record layout.")
        ops = [(opcode.name, value) for opcode, value, _ in pickletools.genops(archive.read(members[0]))
               if opcode.name not in MEMO_PUT]

    def locate(key, start=0):
        return ops.index(("BINUNICODE", key), start) + 1

    def scalar(key, start=0):
        opcode, value = ops[locate(key, start)]
        if opcode not in LITERALS:
            raise ValueError(f"{key} is not a literal.")
        return value

    def literal_map(key):
        first = locate(key)
        if ops[first:first + 2] != [("EMPTY_DICT", None), ("MARK", None)]:
            raise ValueError(f"Unexpected map layout for {key}.")
        start = first + 2
        stop = ops.index(("SETITEMS", None), start)
        items = ops[start:stop]
        if len(items) % 2 or any(opcode not in LITERALS for opcode, _ in items):
            raise ValueError(f"{key} is not a flat map of literals.")
        return {items[index][1]: items[index + 1][1] for index in range(0, len(items), 2)}

    names = literal_map("names")
    if names != dict(enumerate(upstream["classes"])):
        raise ValueError("Checkpoint and source config disagree about class IDs.")
    yaml, args = locate("yaml"), locate("args", locate("names"))
    return {
        "sha256": hashes[0], "training_config_sha256": hashes[1],
        "checkpoint_bytes": checkpoint.stat().st_size,
        "architecture": {"class": ops[locate("model")][1], "base": scalar("model", args),
                         "depth": scalar("depth_multiple", yaml), "width": scalar("width_multiple", yaml),
                         "channels": scalar("channels", yaml), "classes": scalar("nc", yaml)},
        "training": {key: scalar(key, args) for key in ("data", "epochs", "batch", "imgsz")},
        "names": names, "ultralytics": scalar("version"), "date": scalar("date"),
        "embedded_license": scalar("license"), "embedded_metrics": literal_map("train_metrics"),
        "source_config": upstream,
        "pickle_globals": sorted({value.replace(" ", ".", 1) for op, value in ops if op == "GLOBAL"}),
    }


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("checkpoint", type=Path)
    parser.add_argument("config", type=Path)
    args = parser.parse_args()
    print(json.dumps(inspect(args.checkpoint, args.config), indent=2))
