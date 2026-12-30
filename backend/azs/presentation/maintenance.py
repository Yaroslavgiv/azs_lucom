from collections.abc import Callable
from datetime import date
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from azs.application.maintenance import (
    Cycle,
    Journal,
    MaintenanceConflict,
    MaintenanceFilter,
    MaintenanceNotFound,
    ManageMaintenance,
    Status,
)
from azs.application.organization import ScopeFilter
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission
from azs.presentation.organization import filter_query


class CompleteBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    version: int = Field(strict=True, ge=1)


def maintenance_router(work: ManageMaintenance, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1/maintenance", tags=["maintenance"])
    read = require_permission("maintenance.read", current_principal)
    write = require_permission("maintenance.complete", current_principal)

    @router.get("", response_model=Journal)
    def journal(
        actor: Annotated[Principal, Depends(read)],
        scope: Annotated[ScopeFilter, Depends(filter_query)],
        station_id: UUID | None = None,
        assignee_id: UUID | None = None,
        status: Status | None = None,
        month: date | None = None,
        limit: Annotated[int, Query(ge=1, le=100)] = 50,
        offset: Annotated[int, Query(ge=0)] = 0,
    ):
        if month and month.day != 1:
            raise HTTPException(422)
        try:
            filters = MaintenanceFilter(scope, station_id, assignee_id, month, status)
            return work.journal(actor, filters, limit, offset)
        except AccessDenied:
            raise HTTPException(403) from None

    @router.post("/{cycle_id}/complete", response_model=Cycle)
    def complete(cycle_id: UUID, body: CompleteBody, actor: Annotated[Principal, Depends(write)]):
        try:
            return work.complete(actor, cycle_id, body.version)
        except AccessDenied:
            raise HTTPException(403) from None
        except MaintenanceNotFound:
            raise HTTPException(404) from None
        except MaintenanceConflict:
            raise HTTPException(409) from None

    return router
