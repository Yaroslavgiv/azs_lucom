from dataclasses import dataclass
from datetime import datetime
from typing import Literal, Protocol
from uuid import UUID

from azs.application.organization import Page
from azs.domain.access import Principal


class RequestNotFound(Exception):
    pass


class RequestConflict(Exception):
    pass


@dataclass(frozen=True)
class RequestCreate:
    command_id: UUID
    category_id: UUID
    description: str


@dataclass(frozen=True)
class RequestAction:
    command_id: UUID
    expected_version: int
    action: Literal["start", "submit", "accept", "return", "cancel", "comment"]
    text: str | None


@dataclass(frozen=True)
class RequestView:
    id: UUID
    station_id: UUID
    category_id: UUID
    description: str
    result: str | None
    status: str
    created_by: UUID | None
    assignee_id: UUID | None
    created_at: datetime
    started_at: datetime | None
    closed_at: datetime | None
    due_at: datetime | None
    critical: bool
    contract_rule_id: UUID | None
    overdue: bool
    version: int


@dataclass(frozen=True)
class RequestHistory:
    previous_status: str | None
    new_status: str
    reason: str | None
    actor_id: UUID | None
    occurred_at: datetime


@dataclass(frozen=True)
class RequestComment:
    body: str
    author_id: UUID
    purpose: str
    created_at: datetime


@dataclass(frozen=True)
class RequestDetail:
    request: RequestView
    history: list[RequestHistory]
    comments: list[RequestComment]


class RequestRepository(Protocol):
    def list(self, actor: Principal, station_id: UUID, limit: int, offset: int) -> Page[RequestView]: ...
    def detail(self, actor: Principal, request_id: UUID) -> RequestDetail: ...
    def create(self, actor: Principal, station_id: UUID, command: RequestCreate) -> RequestView: ...
    def execute(self, actor: Principal, request_id: UUID, command: RequestAction) -> RequestView: ...


class ManageRequests:
    def __init__(self, repository: RequestRepository):
        self._repository = repository

    def list(self, actor: Principal, station_id: UUID, limit: int, offset: int):
        actor.require("request.read")
        return self._repository.list(actor, station_id, limit, offset)

    def detail(self, actor: Principal, request_id: UUID):
        actor.require("request.read")
        return self._repository.detail(actor, request_id)

    def create(self, actor: Principal, station_id: UUID, command: RequestCreate):
        actor.require("request.create")
        return self._repository.create(actor, station_id, command)

    def execute(self, actor: Principal, request_id: UUID, command: RequestAction):
        actor.require("request.act")
        return self._repository.execute(actor, request_id, command)
