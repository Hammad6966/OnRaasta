import logging
from ipaddress import ip_address

import anyio
from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field, ValidationError, field_validator
from starlette.concurrency import run_in_threadpool
from starlette.datastructures import UploadFile
from starlette.formparsers import MultiPartException, MultiPartParser
from starlette.requests import ClientDisconnect

from diagnosis_model import ModelBusy, ModelUnavailable
from image_diagnosis import InvalidPhoto, MAX_FILE_BYTES, SOURCE
from internal_access import require_internal
from routers.estimate import CostRange

router = APIRouter(prefix="/diagnose", tags=["diagnose"])
LOGGER = logging.getLogger(__name__)
MAX_BODY_BYTES = 32 * 1024


class TextDiagnoseRequest(BaseModel):
    text: str = Field(strict=True, min_length=1, max_length=2000)

    @field_validator("text")
    @classmethod
    def non_blank(cls, value: str) -> str:
        value = value.strip()
        if not value or "\x00" in value:
            raise ValueError("Provide a non-blank breakdown description")
        return value


class TextDiagnoseResponse(BaseModel):
    fault_class: str
    confidence: float
    cost_range: CostRange
    skill_required: str


@router.post(
    "/text", response_model=TextDiagnoseResponse, dependencies=[Depends(require_internal)],
    responses={413: {"description": "Body exceeds 32 KiB"},
               422: {"description": "Invalid breakdown description"},
               503: {"description": "Text diagnosis is busy or unavailable"}},
    openapi_extra={"requestBody": {"required": True, "content": {
        "application/json": {"schema": TextDiagnoseRequest.model_json_schema()},
    }}},
)
async def diagnose_text(request: Request) -> TextDiagnoseResponse:
    payload = bytearray()
    async for chunk in request.stream():
        if len(payload) + len(chunk) > MAX_BODY_BYTES:
            raise HTTPException(413, "Diagnosis request body is too large")
        payload.extend(chunk)
    try:
        body = TextDiagnoseRequest.model_validate_json(payload)
    except ValidationError:
        raise HTTPException(
            422, "Send a JSON object with a non-blank text string of up to 2000 characters",
        ) from None

    try:
        fault_class, confidence = await request.app.state.diagnosis.predict(body.text)
    except ModelBusy:
        raise HTTPException(503, "Text diagnosis is busy", headers={"Retry-After": "1"}) from None
    except ModelUnavailable:
        raise HTTPException(503, "Text diagnosis model unavailable") from None
    except Exception as error:
        LOGGER.error("Text diagnosis failed (%s)", type(error).__name__)
        raise HTTPException(503, "Text diagnosis inference failed") from None

    entry = request.app.state.cost_ranges[fault_class]
    return TextDiagnoseResponse(
        fault_class=fault_class,
        confidence=confidence,
        cost_range=entry,
        skill_required=entry.skill_required,
    )


def require_local_image_access(request: Request):
    try:
        local = request.client and ip_address(request.client.host).is_loopback
    except ValueError:
        local = False
    if (not local or request.url.hostname not in {"127.0.0.1", "localhost", "::1", "10.0.2.2"} or
            request.headers.get("origin") or "forwarded" in request.headers or
            any(key.startswith("x-forwarded-") for key in request.headers)):
        raise HTTPException(403, "Image diagnosis is restricted to local development")


@router.get("/image/status")
async def image_status(request: Request):
    require_local_image_access(request)
    models = list(request.app.state.image_diagnosis.detectors)
    return {"source": SOURCE, "available": bool(models), "models": models}


class UploadTooLarge(MultiPartException):
    pass


async def bounded_image_stream(request):
    size = 0
    try:
        async for chunk in request.stream():
            size += len(chunk)
            if size > 3 * MAX_FILE_BYTES + 64 * 1024:
                raise UploadTooLarge("Image request body exceeds the upload limit")
            yield chunk
    except ClientDisconnect as error:
        raise MultiPartException("Image request disconnected") from error


async def read_photos(request):
    content_type = request.headers.get("content-type", "").split(";", 1)[0].strip().lower()
    if content_type != "multipart/form-data":
        raise HTTPException(415, "Send multipart/form-data with repeated images fields")
    try:
        form = await MultiPartParser(request.headers, bounded_image_stream(request),
                                     max_files=3, max_fields=0).parse()
    except UploadTooLarge as error:
        raise HTTPException(413, error.message) from None
    except (MultiPartException, ValueError):
        raise HTTPException(422, "Provide one to three photos in images fields") from None
    try:
        items = form.multi_items()
        if not items or any(name != "images" or not isinstance(file, UploadFile) for name, file in items):
            raise HTTPException(422, "Provide one to three photos in images fields")
        payloads = []
        for _, file in items:
            if file.size is not None and file.size > MAX_FILE_BYTES:
                raise HTTPException(413, "Each photo must be at most 5 MiB")
            payload = await file.read(MAX_FILE_BYTES + 1)
            if len(payload) > MAX_FILE_BYTES:
                raise HTTPException(413, "Each photo must be at most 5 MiB")
            payloads.append(payload)
        return payloads
    finally:
        await form.close()


@router.post("/image", openapi_extra={"requestBody": {"required": True, "content": {
    "multipart/form-data": {"schema": {"type": "object", "required": ["images"],
        "properties": {"images": {"type": "array", "minItems": 1, "maxItems": 3,
                                  "items": {"type": "string", "format": "binary"}}}}},
}}})
async def diagnose_image(request: Request):
    require_local_image_access(request)
    runtime = request.app.state.image_diagnosis
    if not runtime.detectors:
        raise HTTPException(503, "Image diagnosis model unavailable")
    try:
        runtime.uploads.acquire_nowait()
    except anyio.WouldBlock:
        raise HTTPException(503, "Image diagnosis is busy", headers={"Retry-After": "1"}) from None
    try:
        photos = await read_photos(request)
        try:
            runtime.slots.acquire_nowait()
        except anyio.WouldBlock:
            raise HTTPException(503, "AI inference is busy", headers={"Retry-After": "1"}) from None
        try:
            return await run_in_threadpool(runtime.predict, photos)
        except InvalidPhoto as error:
            raise HTTPException(422, str(error)) from None
        except Exception as error:
            LOGGER.error("Image diagnosis failed (%s)", type(error).__name__)
            raise HTTPException(503, "Image diagnosis inference failed") from None
        finally:
            runtime.slots.release()
    finally:
        runtime.uploads.release()
