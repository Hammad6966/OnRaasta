import json
from contextlib import asynccontextmanager
from pathlib import Path

import uvicorn
from fastapi import FastAPI
from fastapi.middleware.cors import CORSMiddleware
from fastapi.responses import JSONResponse

from diagnosis_model import LABELS, DiagnosisRuntime
from image_diagnosis import ImageDiagnosis
from routers import diagnose, recommend

@asynccontextmanager
async def lifespan(app: FastAPI):
    path = Path(__file__).parent / "data" / "cost_ranges.json"
    app.state.cost_ranges = json.loads(path.read_text(encoding="utf-8"))
    if set(app.state.cost_ranges) != set(LABELS):
        raise ValueError("Diagnosis cost ranges do not cover the classifier labels")
    app.state.diagnosis = DiagnosisRuntime()
    await app.state.diagnosis.load()
    app.state.image_diagnosis = ImageDiagnosis(app.state.diagnosis.slots)
    await app.state.image_diagnosis.load()
    yield


app = FastAPI(title="OnRaasta AI Service", version="1.0.0", lifespan=lifespan)

app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_methods=["*"],
    allow_headers=["*"],
)

app.include_router(diagnose.router)
app.include_router(recommend.router)


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/ready")
def ready():
    runtime = app.state.diagnosis
    return JSONResponse(
        {"status": "ready" if runtime.ready else "unavailable", "variant": runtime.variant},
        status_code=200 if runtime.ready else 503,
    )


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
