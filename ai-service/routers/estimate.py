"""Provisional PKR guidance based on the existing fault catalog."""

from typing import Annotated

from fastapi import APIRouter, Query, Request
from pydantic import BaseModel, ConfigDict, Field, model_validator

router = APIRouter(tags=["estimate"])


class CostRange(BaseModel):
    model_config = ConfigDict(strict=True)
    min_pkr: int = Field(ge=0, le=100_000_000)
    max_pkr: int = Field(ge=0, le=100_000_000)

    @model_validator(mode="after")
    def ordered(self):
        if self.min_pkr > self.max_pkr:
            raise ValueError("Minimum cost exceeds maximum")
        return self


class CatalogEntry(CostRange):
    skill_required: str = Field(min_length=1, max_length=100)


class Estimate(BaseModel):
    fault_class: str
    currency: str = "PKR"
    indicative: bool = True
    vehicle_scope: str = "generic"
    cost_range: CostRange | None


@router.get("/estimate", response_model=Estimate)
def estimate(request: Request, fault_class: Annotated[str, Query(min_length=1, max_length=64)]):
    key = fault_class.strip().lower()
    entry = request.app.state.cost_ranges.get(key) if key != "unknown" else None
    return Estimate(fault_class=key if entry else "unknown", cost_range=entry)
