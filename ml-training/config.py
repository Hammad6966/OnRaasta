from pathlib import Path

ROOT = Path(__file__).resolve().parent
MODEL_ID = "distilbert/distilbert-base-multilingual-cased"
MODEL_REVISION = "45c032ab32cc946ad88a166f7cb282f58c753c2e"
MODEL_LICENSE = "Apache-2.0"
LABELS = (
    "flat_tire", "dead_battery", "engine_overheating", "oil_leak",
    "brake_failure", "transmission_issue", "electrical_fault", "fuel_problem",
    "ac_fault", "suspension_issue", "coolant_leak", "unknown",
)
LABEL_TO_ID = {label: index for index, label in enumerate(LABELS)}
LANGUAGES = ("en", "roman_ur", "ur", "mixed")
SEED = 42
MAX_LENGTH = 128
THRESHOLD = 0.65
UNKNOWN = "unknown"
