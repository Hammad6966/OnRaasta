"""Generate and audit the portable, deterministic OnRaasta dataset."""

import argparse
import csv
import hashlib
import itertools
import json
import random
import unicodedata
from collections import Counter, defaultdict
from pathlib import Path

from config import LABELS, LANGUAGES, ROOT, SEED, UNKNOWN

DATA = ROOT / "data"
SPLITS = ("train", "validation", "test", "challenge")
LICENSE = "CC0-1.0"
NEAR_DUPLICATE_THRESHOLD = 0.80
OOD_SEED_GROUPS = {"u02", "u03", "u05", "u09"}

# Each partition owns its wrapper inventory. A family also stays together
# across every parallel rendition and spelling change.
FRAMES = {
    "en": (
        (("", "I need help:", "Here's the symptom:", "I'm reporting this because"),
         ("", "It happened today.", "I pulled over when I could.", "Can someone check it?")),
        (("", "What I noticed:", "Something went wrong:", "My car has this problem:"),
         ("", "This started on my last trip.", "I'm waiting by the car.", "Any idea what to check?")),
        (("", "I'm having trouble:", "The main issue is this:", "This is what happened:"),
         ("", "It's still happening.", "I can't continue like this.", "I need roadside help.")),
    ),
    "roman_ur": (
        (("", "madad chahiye:", "meri report yeh hai:", "masla yeh ho raha hai:"),
         ("", "aaj se yeh shuru hua.", "mauqa milte hi side pe rok li.", "koi dekh sakta hai?")),
        (("", "jo maine dekha:", "gari mein yeh dikkat hai:", "ab yeh ho gaya:"),
         ("", "pichle chakkar mein shuru hua.", "gari ke paas intizar kar raha hun.", "kya check karun?")),
        (("", "zara madad kar dein:", "asal baat yeh hai:", "scene aisa hai:"),
         ("", "ab bhi yahi haal hai.", "is halat mein aage jana mushkil hai.", "sarak par help chahiye.")),
    ),
    "ur": (
        (("", "مدد چاہیے:", "میری رپورٹ یہ ہے:", "مسئلہ یہ ہو رہا ہے:"),
         ("", "یہ آج سے شروع ہوا۔", "موقع ملتے ہی میں نے گاڑی کنارے لگا دی۔", "کیا کوئی دیکھ سکتا ہے؟")),
        (("", "میں نے یہ دیکھا:", "گاڑی میں یہ دقت ہے:", "اب یہ ہو گیا ہے:"),
         ("", "پچھلے سفر میں شروع ہوا۔", "میں گاڑی کے پاس انتظار کر رہا ہوں۔", "کیا دیکھنا چاہیے؟")),
        (("", "ذرا مدد کر دیں:", "اصل بات یہ ہے:", "ہوا یہ ہے:"),
         ("", "ابھی بھی یہی حال ہے۔", "اس حالت میں آگے جانا مشکل ہے۔", "سڑک پر مدد چاہیے۔")),
    ),
    "mixed": (
        (("Vehicle problem:", "Roadside help chahiye:", "Driver report:", "Quick update:"),
         ("", "Please check.", "Abhi service chahiye.", "گاڑی سڑک کے کنارے ہے۔")),
        (("Breakdown note:", "Current symptoms:", "Driving issue:", "Car ka scene:"),
         ("", "Any mechanic available?", "I just stopped the car.", "مدد مل سکتی ہے؟")),
        (("Need help with the car:", "Problem during my drive:", "Service request:", "Roadside issue:"),
         ("", "Please send advice.", "Can't keep driving like this.", "ابھی بھی مسئلہ ہے۔")),
    ),
}

SPELLINGS = {
    "en": (("tyre", "tire"), ("colour", "color"), ("brake", "brke"), ("battery", "batery"),
           ("temperature", "temprature"), ("radiator", "radiater"), ("engine", "engin")),
    "roman_ur": (("gari", "gaari"), ("nahi", "nai"), ("pani", "paani"), ("awaz", "awaaz"),
                 ("bohat", "bht"), ("raha", "rha"), ("pahia", "pahiya")),
    "ur": (("گاڑی", "گا ڑی"), ("نہیں", "نہی"), ("آواز", "اواز"), ("پانی", "پاني"),
           ("اسٹارٹ", "سٹارٹ"), ("گیئر", "گیر")),
}


def tsv(name):
    with (DATA / name).open(encoding="utf-8", newline="") as source:
        return list(csv.DictReader(source, delimiter="\t"))


def normalize(text):
    text = unicodedata.normalize("NFKC", text).casefold()
    text = text.translate(str.maketrans("يكۀە", "یکہہ"))
    letters = []
    for char in text:
        category = unicodedata.category(char)
        if category.startswith("M") or char in "\u0640\u200c\u200d":
            continue
        letters.append(char if char.isalnum() else " ")
    return " ".join("".join(letters).split())


def typo(text, language):
    for old, new in SPELLINGS[language]:
        if old in text:
            return text.replace(old, new, 1)
    return text


def build_rows():
    groups = defaultdict(list)
    for scenario in tsv("scenarios.tsv"):
        groups[scenario["label"]].append(scenario)
    if set(groups) != set(LABELS) or any(len(group) != 10 for group in groups.values()):
        raise ValueError("Expected ten scenario families per diagnosis label.")
    randomizer = random.Random(SEED)
    rows = {split: [] for split in SPLITS}
    core_audit = []
    for label in LABELS:
        families = sorted(groups[label], key=lambda row: row["group_id"])
        randomizer.shuffle(families)
        for rank, family in enumerate(families):
            split_index = 0 if rank < 8 else rank - 7
            split = SPLITS[split_index]
            group_id = family["group_id"]
            kind = "known"
            if label == UNKNOWN:
                kind = "ood" if group_id in OOD_SEED_GROUPS else "ambiguous"
            for language_index, language in enumerate(LANGUAGES):
                quota = 12 + int((rank % 2 == 0) == (language_index < 2))
                if language != "mixed":
                    core_audit.append((split, group_id, family[language]))
                prefixes, suffixes = FRAMES[language][split_index]
                frames = list(itertools.product(prefixes, suffixes))
                # Keep the seed form, then rotate the nonempty wrappers to spread usage.
                rest = frames[1:]
                offset = (rank * 3 + language_index) % len(rest)
                wrappers = frames[:1] + rest[offset:] + rest[:offset]
                for variant, (prefix, suffix) in enumerate(wrappers[:quota]):
                    base_language = language
                    if language == "mixed":
                        base_language = ("roman_ur", "ur")[variant % 2]
                    seed_text = family[base_language]
                    body = typo(seed_text, base_language) if variant % 4 == 3 else seed_text
                    if suffix:
                        text = " ".join(part for part in (prefix, body.rstrip(".۔") + ".", suffix) if part)
                    else:
                        text = " ".join(part for part in (prefix, body) if part)
                    if prefix or suffix:
                        template_id = f"{split}:{language}:{frames.index((prefix, suffix))}"
                        provenance = "spelling_augmented" if body != seed_text else "template_generated"
                    else:
                        text, template_id, provenance = body, None, "ai_authored_seed"
                    rows[split].append(dict(
                        id=f"{group_id}-{language}-{variant:02}", group_id=group_id,
                        label=label, language=language, split=split, text=text,
                        source="onraasta_seed_v1", license=LICENSE,
                        provenance=provenance, template_id=template_id,
                        kind=kind,
                    ))
    for row_index, row in enumerate(tsv("challenge.tsv"), 1):
        group_id = f"challenge-{row_index:03}"
        core_audit.append(("challenge", group_id, row["text"]))
        rows["challenge"].append(dict(
            **row, id=group_id, group_id=group_id, split="challenge",
            source="onraasta_challenge_v1", license=LICENSE,
            provenance="ai_authored_challenge", template_id=None,
        ))
    return rows, core_audit


def validate_rows(rows):
    ids, text_index, groups, templates = set(), {}, {}, {}
    for split, examples in rows.items():
        for row in examples:
            sample_id = row["id"]
            text = normalize(row["text"])
            if sample_id in ids or not text:
                raise ValueError(f"Duplicate ID or blank example: {sample_id}")
            ids.add(sample_id)
            if text in text_index:
                raise ValueError(f"Normalized duplicate: {text_index[text]} and {sample_id}")
            text_index[text] = sample_id
            if row["split"] != split or row["label"] not in LABELS or row["language"] not in LANGUAGES:
                raise ValueError(f"Invalid split, label or language: {sample_id}")
            expected_kinds = {"ambiguous", "ood"} if row["label"] == UNKNOWN else {"known"}
            if row["kind"] not in expected_kinds:
                raise ValueError(f"Invalid rejection example kind: {sample_id}")
            group = (split, row["label"])
            if groups.setdefault(row["group_id"], group) != group:
                raise ValueError(f"Scenario group crosses splits or labels: {sample_id}")
            template = row["template_id"]
            if template and templates.setdefault(template, split) != split:
                raise ValueError(f"Template crosses splits: {sample_id}")
    for split, expected in (("train", 400), ("validation", 50), ("test", 50)):
        counts = Counter(row["label"] for row in rows[split])
        if counts != {label: expected for label in LABELS}:
            raise ValueError(f"Unexpected class distribution in {split}: {counts}")


def near_duplicates(core_examples):
    def grams(text):
        text = f" {normalize(text)} "
        return {text[index:index + 3] for index in range(len(text) - 2)}

    tokenized = [(split, group, grams(text)) for split, group, text in core_examples]
    matches = []
    for left, right in itertools.combinations(tokenized, 2):
        if left[1] == right[1] or not left[2] or not right[2]:
            continue
        similarity = len(left[2] & right[2]) / len(left[2] | right[2])
        if similarity >= NEAR_DUPLICATE_THRESHOLD:
            matches.append(dict(
                left_id=left[1], right_id=right[1], left_split=left[0], right_split=right[0],
                similarity=round(similarity, 4),
            ))
    return matches


def encode_rows(rows):
    return ("".join(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n" for row in rows)
            .encode("utf-8"))


def prepare(destination, *, check=False):
    rows, cores = build_rows()
    validate_rows(rows)
    near = near_duplicates(cores)
    if any(match["left_split"] != match["right_split"] for match in near):
        raise ValueError(f"Cross-split near duplicate candidate requires review: {near}")
    files = {f"{split}.jsonl": encode_rows(examples) for split, examples in rows.items()}
    manifest = {
        "version": 1, "seed": SEED, "labels": list(LABELS), "base_families": 120,
        "source_license": LICENSE, "near_duplicate_method": "normalized character trigram Jaccard",
        "near_duplicate_threshold": NEAR_DUPLICATE_THRESHOLD, "near_duplicate_inputs": len(cores),
        "near_duplicate_candidates": near, "normalized_duplicates": 0,
        "splits": {
            split: {
                "rows": len(examples),
                "sha256": hashlib.sha256(files[f"{split}.jsonl"]).hexdigest(),
                "by_label": dict(Counter(row["label"] for row in examples)),
                "by_language": dict(Counter(row["language"] for row in examples)),
                "by_provenance": dict(Counter(row["provenance"] for row in examples)),
                "by_kind": dict(Counter(row["kind"] for row in examples)),
            } for split, examples in rows.items()
        },
    }
    files["manifest.json"] = (json.dumps(manifest, indent=2, sort_keys=True) + "\n").encode("utf-8")
    if not check:
        destination.mkdir(parents=True, exist_ok=True)
    for name, content in files.items():
        path = destination / name
        if check:
            if path.read_bytes() != content:
                raise ValueError(f"Dataset artifact differs from regeneration: {path}")
        else:
            path.write_bytes(content)
    print(", ".join(f"{name}={len(examples)}" for name, examples in rows.items()))
    print(f"Exact duplicates: 0. Near-duplicate candidates: {len(near)}.")
    return manifest


def read_split(dataset, split):
    if split not in SPLITS:
        raise ValueError(f"Unknown split: {split}")
    manifest = json.loads((dataset / "manifest.json").read_text(encoding="utf-8"))
    if manifest["labels"] != list(LABELS):
        raise ValueError("Dataset label order differs from the diagnosis contract.")
    data = (dataset / f"{split}.jsonl").read_bytes()
    if hashlib.sha256(data).hexdigest() != manifest["splits"][split]["sha256"]:
        raise ValueError(f"Hash mismatch in dataset split: {split}")
    return [json.loads(line) for line in data.decode("utf-8").splitlines()]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, default=DATA / "draft")
    parser.add_argument("--check", action="store_true", help="Verify existing artifacts byte for byte.")
    arguments = parser.parse_args()
    prepare(arguments.output, check=arguments.check)
