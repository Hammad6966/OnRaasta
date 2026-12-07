"""Download the licensed Wikimedia pilot previews to the ignored fixture directory."""

import csv
import hashlib
import json
from pathlib import Path
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import Request, urlopen

ROOT = Path(__file__).resolve().parent
MAX_BYTES = 4 * 1024**2


def fetch():
    target = ROOT / "fixtures"
    target.mkdir(exist_ok=True)
    with (ROOT / "fixtures.tsv").open(encoding="utf-8", newline="") as source:
        rows = list(csv.DictReader(source, delimiter="\t"))
    completed = []
    limit_message = None
    for row in rows:
        filename = row["commons_title"].replace(" ", "_")
        digest = hashlib.md5(filename.encode(), usedforsecurity=False).hexdigest()
        escaped = quote(filename)
        thumb = f"{row['preview_width']}px-{escaped}"
        url = f"https://upload.wikimedia.org/wikipedia/commons/thumb/{digest[0]}/{digest[:2]}/{escaped}/{thumb}"
        path = target / row["file"]
        existing = path.exists()
        if existing:
            with path.open("rb") as source:
                content = source.read(MAX_BYTES + 1)
        else:
            request = Request(url, headers={"User-Agent": "OnRaasta-FYP-image-evaluation/1.0 (academic fixture retrieval)"})
            try:
                with urlopen(request, timeout=30) as response:
                    content = response.read(MAX_BYTES + 1)
            except HTTPError as error:
                if error.code == 429:
                    retry = error.headers.get("Retry-After")
                    detail = f" Retry-After: {retry}." if retry else ""
                    limit_message = f"Wikimedia rate-limited {path.name}.{detail} Retry later."
                    break
                raise
        if hashlib.sha256(content).hexdigest() != row["sha256"]:
            raise ValueError(f"Preview differs from the recorded fixture: {path.name}.")
        if not existing:
            with path.open("xb") as output:
                output.write(content)
        row["source"] = f"https://commons.wikimedia.org/wiki/File:{escaped}"
        row["download"] = url
        completed.append(row)
    (target / "downloaded.json").write_text(
        json.dumps(completed, indent=2, ensure_ascii=False) + "\n", encoding="utf-8",
    )
    print(f"Prepared {len(completed)}/{len(rows)} fixture previews in {target}")
    if limit_message:
        raise SystemExit(limit_message)


if __name__ == "__main__":
    fetch()
