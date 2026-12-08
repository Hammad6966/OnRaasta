import json
from contextlib import asynccontextmanager
from pathlib import Path

import uvicorn
from fastapi import Depends, FastAPI
from fastapi.responses import JSONResponse

from diagnosis_model import LABELS, DiagnosisRuntime
from image_diagnosis import ImageDiagnosis
from internal_access import require_internal
from routers import diagnose, estimate, recommend

@asynccontextmanager
async def lifespan(app: FastAPI):
    path = Path(__file__).parent / "data" / "cost_ranges.json"
    catalog = json.loads(path.read_text(encoding="utf-8"))
    if set(catalog) != set(LABELS):
        raise ValueError("Diagnosis cost ranges do not cover the classifier labels")
    app.state.cost_ranges = {fault: estimate.CatalogEntry.model_validate(entry)
                             for fault, entry in catalog.items()}
    app.state.diagnosis = DiagnosisRuntime()
    await app.state.diagnosis.load()
    app.state.image_diagnosis = ImageDiagnosis(app.state.diagnosis.slots)
    await app.state.image_diagnosis.load()
    yield


app = FastAPI(title="OnRaasta AI Service", version="1.0.0", lifespan=lifespan)

app.include_router(diagnose.router)
app.include_router(estimate.router, dependencies=[Depends(require_internal)])
app.include_router(recommend.router, dependencies=[Depends(require_internal)])


@app.get("/health")
def health():
    return {"status": "ok"}


@app.get("/ready")
def ready():
    runtime = app.state.diagnosis
    return JSONResponse(
        {"status": "ready" if runtime.ready else "unavailable"},
        status_code=200 if runtime.ready else 503,
    )


if __name__ == "__main__":
    uvicorn.run(app, host="0.0.0.0", port=8000)
