FROM python:3.12-slim

WORKDIR /app
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    ONRAASTA_DIAGNOSIS_MODEL_DIR=/opt/onraasta/model \
    ONRAASTA_DIAGNOSIS_VARIANT=int8 \
    ONRAASTA_DIAGNOSIS_THREADS=1 \
    ONRAASTA_DIAGNOSIS_CONCURRENCY=1

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt
COPY main.py diagnosis_model.py image_diagnosis.py internal_access.py ./
COPY routers/ ./routers/
COPY data/ ./data/

USER 10001:10001
EXPOSE 8000
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--workers", "1"]
