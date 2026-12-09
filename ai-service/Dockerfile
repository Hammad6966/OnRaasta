# syntax=docker/dockerfile:1
FROM python:3.12-slim AS runtime

WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    TOKENIZERS_PARALLELISM=false \
    ONRAASTA_DIAGNOSIS_MODEL_DIR=/opt/onraasta/model \
    ONRAASTA_DIAGNOSIS_VARIANT=int8 \
    ONRAASTA_DIAGNOSIS_THREADS=1 \
    ONRAASTA_DIAGNOSIS_CONCURRENCY=1

COPY requirements-runtime.txt ./
RUN pip install --no-cache-dir -r requirements-runtime.txt
COPY main.py diagnosis_model.py image_diagnosis.py internal_access.py model_artifacts.py ./
COPY routers/ ./routers/
COPY data/ ./data/

USER 10001:10001
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1", "--no-proxy-headers"]

FROM runtime AS nlp-bundle
ENV ONRAASTA_DIAGNOSIS_PROFILE=low-memory ONRAASTA_TEXT_ONLY=1
COPY --from=nlp_artifact --chown=10001:10001 /model.int8.onnx /labels.json /metadata.json /tokenizer.json /opt/onraasta/model/
RUN python model_artifacts.py /opt/onraasta/model --variant int8

FROM runtime AS local-development
USER root
COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
USER 10001:10001

FROM python:3.12-slim AS release-artifacts
ADD --checksum=sha256:f58fc6482c10f6995a5f9679d771856d1b6f28a55297e77df9bf841d52f13382 https://github.com/Hammad6966/OnRaasta/releases/download/nlp-int8-v1/onraasta-distilbert-int8-38e8ec90.zip /tmp/nlp-int8.zip
RUN python - <<'PY'
from pathlib import Path
from shutil import copyfileobj
from zipfile import ZipFile

archive = Path("/tmp/nlp-int8.zip")
if archive.stat().st_size != 88_874_973:
    raise ValueError("Unexpected INT8 release archive size")

output = Path("/model")
output.mkdir()
with ZipFile(archive) as bundle:
    for name in ("model.int8.onnx", "tokenizer.json", "labels.json", "metadata.json"):
        with bundle.open(name) as source, (output / name).open("xb") as target:
            copyfileobj(source, target, length=1024**2)
PY

FROM runtime AS production
ENV ONRAASTA_DIAGNOSIS_PROFILE=low-memory ONRAASTA_TEXT_ONLY=1
COPY --from=release-artifacts --chown=10001:10001 /model/ /opt/onraasta/model/
RUN python model_artifacts.py /opt/onraasta/model --variant int8
