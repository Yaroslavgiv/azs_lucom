from collections.abc import Callable
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field, StringConstraints

from azs.application.requests import (
    ManageRequests,
    RequestAction,
    RequestConflict,
    RequestCreate,
    RequestDetail,
    RequestNotFound,
    RequestView,
)
from azs.domain.access import Principal
from azs.presentation.access import require_permission

Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=10000)]


class CreateBody(BaseModel):
    command_id: UUID
    category_id: UUID
    description: Text


class CommandBody(BaseModel):
    command_id: UUID
    expected_version: int = Field(ge=1)
    action: Literal["start", "submit", "accept", "return", "cancel", "comment"]
    text: Text | None = None


class RequestPage(BaseModel):
    items: list[RequestView]
    total: int


def _run(action):
    try:
        return action()
    except RequestNotFound:
        raise HTTPException(404) from None
    except RequestConflict:
        raise HTTPException(409) from None


def request_router(work: ManageRequests, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["requests"])
    read = require_permission("request.read", current_principal)
    create = require_permission("request.create", current_principal)
    act = require_permission("request.act", current_principal)

    @router.get("/stations/{station_id}/requests", response_model=RequestPage)
    def items(station_id: UUID, actor: Annotated[Principal, Depends(read)],
              limit: Annotated[int, Query(ge=1, le=100)] = 50,
              offset: Annotated[int, Query(ge=0)] = 0):
        page = _run(lambda: work.list(actor, station_id, limit, offset))
        return RequestPage(items=page.items, total=page.total)

    @router.get("/requests/{request_id}", response_model=RequestDetail)
    def detail(request_id: UUID, actor: Annotated[Principal, Depends(read)]):
        return _run(lambda: work.detail(actor, request_id))

    @router.post("/stations/{station_id}/requests", response_model=RequestView, status_code=201)
    def new(station_id: UUID, body: CreateBody, actor: Annotated[Principal, Depends(create)]):
        return _run(lambda: work.create(actor, station_id, RequestCreate(**body.model_dump())))

    @router.post("/requests/{request_id}/commands", response_model=RequestView)
    def command(request_id: UUID, body: CommandBody, actor: Annotated[Principal, Depends(act)]):
        return _run(lambda: work.execute(actor, request_id, RequestAction(**body.model_dump())))

    return router
