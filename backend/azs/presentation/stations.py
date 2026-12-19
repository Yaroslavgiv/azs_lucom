from collections.abc import Callable
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Response
from pydantic import BaseModel, Field, StringConstraints

from azs.application.stations import (
    ManageStations,
    NewStation,
    RegionOption,
    StationCard,
    StationConflict,
    StationFields,
    StationNotFound,
)
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission


class StationBody(BaseModel):
    number: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=80)]
    name: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=200)]
    address: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=500)]
    latitude: float = Field(ge=-90, le=90, allow_inf_nan=False)
    longitude: float = Field(ge=-180, le=180, allow_inf_nan=False)
    region_id: UUID
    manager_contact: Annotated[str, StringConstraints(strip_whitespace=True, max_length=300)] | None
    input_method: Literal["coordinates"]

    def fields(self) -> StationFields:
        return StationFields(**self.model_dump(exclude={"crew_id", "specialist_id", "expected_version"}))


class CreateBody(StationBody):
    crew_id: UUID
    specialist_id: UUID


class UpdateBody(StationBody):
    expected_version: int = Field(ge=1)


class ArchiveBody(BaseModel):
    expected_version: int = Field(ge=1)


def _execute(action):
    try:
        return action()
    except AccessDenied:
        raise HTTPException(403) from None
    except StationNotFound:
        raise HTTPException(404) from None
    except StationConflict:
        raise HTTPException(409) from None


def station_router(stations: ManageStations, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["stations"])
    read = require_permission("station.read", current_principal)
    write = require_permission("station.manage", current_principal)

    @router.get("/stations/{station_id}/card", response_model=StationCard)
    def card(station_id: UUID, actor: Annotated[Principal, Depends(read)]):
        return _execute(lambda: stations.card(actor, station_id))

    @router.get("/station-regions", response_model=list[RegionOption])
    def regions(actor: Annotated[Principal, Depends(write)]):
        return _execute(lambda: stations.regions(actor))

    @router.post("/stations", response_model=StationCard, status_code=201)
    def create(body: CreateBody, actor: Annotated[Principal, Depends(write)]):
        command = NewStation(body.fields(), body.crew_id, body.specialist_id)
        return _execute(lambda: stations.create(actor, command))

    @router.patch("/stations/{station_id}", response_model=StationCard)
    def update(station_id: UUID, body: UpdateBody, actor: Annotated[Principal, Depends(write)]):
        return _execute(lambda: stations.update(actor, station_id, body.fields(), body.expected_version))

    @router.post("/stations/{station_id}/archive", status_code=204)
    def archive(station_id: UUID, body: ArchiveBody, actor: Annotated[Principal, Depends(write)]):
        _execute(lambda: stations.archive(actor, station_id, body.expected_version))
        return Response(status_code=204)

    return router
