from collections.abc import Callable
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException

from azs.application.assignments import (
    Assignment,
    AssignmentConflict,
    AssignmentNotFound,
    AssignmentTarget,
    ManageAssignments,
    Transfer,
)
from azs.domain.access import Principal
from azs.presentation.access import require_permission


def assignment_router(manage: ManageAssignments, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["assignments"])
    access = require_permission("assignment.manage", current_principal)

    @router.get("/stations/{station_id}/assignment", response_model=Assignment)
    def current(station_id: UUID, actor: Annotated[Principal, Depends(access)]):
        try:
            return manage.current(actor, station_id)
        except AssignmentNotFound:
            raise HTTPException(404) from None

    @router.get("/stations/{station_id}/assignment/history", response_model=list[Assignment])
    def history(station_id: UUID, actor: Annotated[Principal, Depends(access)]):
        try:
            return manage.history(actor, station_id)
        except AssignmentNotFound:
            raise HTTPException(404) from None

    @router.get("/organization/crews/{crew_id}/specialists", response_model=list[AssignmentTarget])
    def specialists(crew_id: UUID, actor: Annotated[Principal, Depends(access)]):
        try:
            return manage.specialists(actor, crew_id)
        except AssignmentNotFound:
            raise HTTPException(404) from None

    @router.post("/stations/{station_id}/assignment", response_model=Assignment)
    def transfer(station_id: UUID, command: Transfer, actor: Annotated[Principal, Depends(access)]):
        try:
            return manage.transfer(actor, station_id, command)
        except AssignmentNotFound:
            raise HTTPException(404) from None
        except AssignmentConflict:
            raise HTTPException(409) from None

    return router
