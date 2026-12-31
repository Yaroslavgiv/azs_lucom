from collections.abc import Callable
from datetime import date
from typing import Annotated
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field

from azs.application.organization import ScopeFilter
from azs.application.reports import ReadReports, ReportFilter, ReportKind, ReportPage, RequestStatus
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission


class ReportParameters(BaseModel):
    model_config = ConfigDict(extra="forbid")
    management_id: UUID | None = None
    department_id: UUID | None = None
    crew_id: UUID | None = None
    region_id: UUID | None = None
    month: date | None = None
    assignee_id: UUID | None = None
    status: RequestStatus | None = None
    limit: int = Field(default=50, ge=1, le=50)
    offset: int = Field(default=0, ge=0, le=2147483647)


def report_router(service: ReadReports, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1/reports", tags=["reports"])
    access = require_permission("organization.read", current_principal)

    @router.get("/{kind}", response_model=ReportPage)
    def report(
        kind: ReportKind,
        actor: Annotated[Principal, Depends(access)],
        params: Annotated[ReportParameters, Query()],
    ):
        if kind == "equipment" and (params.assignee_id or params.status):
            raise HTTPException(422)
        if params.month and (params.month.day != 1 or params.month.year in {1, 9999}):
            raise HTTPException(422)
        scope = ScopeFilter(
            params.management_id, params.department_id, params.crew_id, params.region_id
        )
        filters = ReportFilter(scope, params.month, params.status, params.assignee_id)
        try:
            return service.page(actor, kind, filters, params.limit, params.offset)
        except AccessDenied:
            raise HTTPException(403) from None

    return router
