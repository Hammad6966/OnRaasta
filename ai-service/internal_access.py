"""Authenticate requests from the Node service without exposing the key."""
import os
import re
from hmac import compare_digest

from fastapi import HTTPException, Request

KEY_PATTERN = re.compile(r"[A-Za-z0-9_-]{32,128}")


async def require_internal(request: Request):
    key = os.getenv("INTERNAL_API_KEY", "")
    if not KEY_PATTERN.fullmatch(key):
        raise HTTPException(503, "Internal API unavailable")
    values = request.headers.getlist("x-internal-api-key")
    if (len(values) != 1 or not KEY_PATTERN.fullmatch(values[0])
            or not compare_digest(values[0], key)):
        raise HTTPException(401, "Internal API authentication required")
