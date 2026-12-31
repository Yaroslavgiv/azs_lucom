from dataclasses import dataclass
from datetime import date, datetime
from typing import Literal, Protocol
from uuid import UUID

from azs.application.organization import ScopeFilter
from azs.domain.access import AccessDenied, Principal

ReportKind = Literal["requests", "equipment"]
RequestStatus = Literal[
    "new", "in_progress", "review", "returned", "closed", "cancelled", "assignment_exception"
]


@dataclass(frozen=True)
class ReportFilter:
    scope: ScopeFilter
    month: date | None
    status: RequestStatus | None
    assignee_id: UUID | None


@dataclass(frozen=True)
class ReportRow:
    id: UUID
    version: int
    station_id: UUID
    station_number: str
    station_name: str
    address: str | None
    region_id: UUID
    region_name: str
    region_code: str
    category: str
    description: str
    recorded_at: datetime


@dataclass(frozen=True)
class RequestRow(ReportRow):
    status: RequestStatus
    assignee_id: UUID | None
    assignee_name: str | None
    critical: bool
    due_at: datetime | None


@dataclass(frozen=True)
class EquipmentRow(ReportRow):
    quantity: int
    condition: str | None
    serial_number: str | None


@dataclass(frozen=True)
class ReportPage:
    items: list[RequestRow | EquipmentRow]
    total: int
    checked_at: datetime
    timezone: str


class ReportRepository(Protocol):
    def page(
        self, actor: Principal, kind: ReportKind, filters: ReportFilter, limit: int, offset: int
    ) -> ReportPage: ...


class ReadReports:
    def __init__(self, repository: ReportRepository):
        self.repository = repository

    def page(
        self, actor: Principal, kind: ReportKind, filters: ReportFilter, limit: int, offset: int
    ) -> ReportPage:
        actor.require("organization.read")
        actor.require("station.read")
        actor.require("request.read" if kind == "requests" else "equipment.read")
        if actor.role != "manager":
            raise AccessDenied()
        return self.repository.page(actor, kind, filters, limit, offset)
