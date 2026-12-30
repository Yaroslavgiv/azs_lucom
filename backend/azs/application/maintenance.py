from dataclasses import dataclass, field
from datetime import date, datetime
from typing import Literal, Protocol
from uuid import UUID

from azs.application.organization import ScopeFilter
from azs.domain.access import AccessDenied, Principal

Status = Literal["pending", "completed", "overdue"]


class MaintenanceConflict(Exception):
    pass


class MaintenanceNotFound(Exception):
    pass


@dataclass(frozen=True)
class MaintenanceFilter:
    scope: ScopeFilter = field(default_factory=ScopeFilter)
    station_id: UUID | None = None
    assignee_id: UUID | None = None
    month: date | None = None
    status: Status | None = None


@dataclass(frozen=True)
class Cycle:
    id: UUID
    station_id: UUID
    station_number: str
    station_name: str
    region_id: UUID
    region_name: str
    address: str | None
    period_month: date
    status: Status
    assignee_id: UUID | None
    assignee_name: str | None
    completed_at: datetime | None
    completed_by: UUID | None
    completed_by_name: str | None
    version: int
    can_complete: bool


@dataclass(frozen=True)
class Journal:
    items: list[Cycle]
    total: int
    current_month: date


class MaintenanceRepository(Protocol):
    def journal(
        self, actor: Principal, filters: MaintenanceFilter, limit: int, offset: int
    ) -> Journal: ...
    def complete(self, actor: Principal, cycle_id: UUID, version: int) -> Cycle: ...


class ManageMaintenance:
    def __init__(self, repository: MaintenanceRepository):
        self._repository = repository

    def journal(
        self, actor: Principal, filters: MaintenanceFilter, limit: int, offset: int
    ) -> Journal:
        actor.require("maintenance.read")
        if actor.role not in {"specialist", "manager"}:
            raise AccessDenied()
        return self._repository.journal(actor, filters, limit, offset)

    def complete(self, actor: Principal, cycle_id: UUID, version: int) -> Cycle:
        actor.require("maintenance.complete")
        actor.require("maintenance.read")
        if actor.role != "specialist":
            raise AccessDenied()
        return self._repository.complete(actor, cycle_id, version)
