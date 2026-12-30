from collections.abc import Callable
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel

from azs.application.organization import (
    Attention,
    CrewSummary,
    ReadOrganization,
    ScopeFilter,
    StationCounts,
    StationSummary,
)
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission


class StationPage(BaseModel):
    items: list[StationSummary]
    total: int


class CrewPage(BaseModel):
    items: list[CrewSummary]
    total: int


def filter_query(
    management_id: UUID | None = None, department_id: UUID | None = None,
    crew_id: UUID | None = None, region_id: UUID | None = None,
) -> ScopeFilter:
    return ScopeFilter(management_id, department_id, crew_id, region_id)


def organization_router(read: ReadOrganization, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["organization"])
    station_access = require_permission("station.read", current_principal)
    crew_access = require_permission("organization.read", current_principal)

    @router.get("/overview", response_model=StationCounts)
    def overview(principal: Annotated[Principal, Depends(crew_access)],
                 filters: Annotated[ScopeFilter, Depends(filter_query)]) -> StationCounts:
        try:
            return read.overview(principal, filters)
        except AccessDenied:
            raise HTTPException(403) from None

    @router.get("/stations", response_model=StationPage)
    def stations(
        principal: Annotated[Principal, Depends(station_access)],
        filters: Annotated[ScopeFilter, Depends(filter_query)],
        limit: Annotated[int, Query(ge=1, le=100)] = 100,
        offset: Annotated[int, Query(ge=0)] = 0,
        attention: Attention | None = None,
    ) -> StationPage:
        try:
            page = read.stations(principal, filters, limit, offset, attention)
        except AccessDenied:
            raise HTTPException(403) from None
        return StationPage(items=page.items, total=page.total)

    @router.get("/stations/{station_id}", response_model=StationSummary)
    def station(
        station_id: UUID, principal: Annotated[Principal, Depends(station_access)],
    ) -> StationSummary:
        result = read.station(principal, station_id)
        if result is None:
            raise HTTPException(404)
        return result

    @router.get("/organization/crews", response_model=CrewPage)
    def crews(
        principal: Annotated[Principal, Depends(crew_access)],
        filters: Annotated[ScopeFilter, Depends(filter_query)],
        limit: Annotated[int, Query(ge=1, le=100)] = 100,
        offset: Annotated[int, Query(ge=0)] = 0,
    ) -> CrewPage:
        page = read.crews(principal, filters, limit, offset)
        return CrewPage(items=page.items, total=page.total)

    return router
