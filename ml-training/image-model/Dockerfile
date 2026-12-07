FROM python:3.11-slim-bookworm
WORKDIR /evaluation
ENV PYTHONUNBUFFERED=1 PYTHONDONTWRITEBYTECODE=1 HOME=/tmp \
    YOLO_CONFIG_DIR=/tmp/ultralytics TORCH_FORCE_WEIGHTS_ONLY_LOAD=1 \
    OMP_NUM_THREADS=1 OPENBLAS_NUM_THREADS=1 MKL_NUM_THREADS=1
RUN apt-get update && apt-get install -y --no-install-recommends libgl1 libglib2.0-0 \
    && rm -rf /var/lib/apt/lists/*
COPY requirements.txt ./
RUN python -m pip install --no-cache-dir --index-url https://download.pytorch.org/whl/cpu \
    torch==2.10.0 torchvision==0.25.0 \
    && python -m pip install --no-cache-dir -r requirements.txt
COPY inspect_checkpoint.py detector.py export_isolated.py benchmark.py ./
USER 65532:65532
