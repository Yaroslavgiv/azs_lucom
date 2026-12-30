from dataclasses import dataclass
from typing import Literal, Protocol
from uuid import UUID

from azs.domain.access import Principal

Attention = Literal["open", "late", "critical", "completed", "pending", "missed"]


@dataclass(frozen=True)
class StationCounts:
    open: int
    late: int
    critical: int
    completed: int
    pending: int
    missed: int


@dataclass(frozen=True)
class ScopeFilter:
    management_id: UUID | None = None
    department_id: UUID | None = None
    crew_id: UUID | None = None
    region_id: UUID | None = None


@dataclass(frozen=True)
class StationSummary:
    id: UUID
    number: str
    name: str
    address: str | None
    management_id: UUID
    department_id: UUID
    crew_id: UUID
    region_id: UUID
    region_name: str
    latitude: float | None
    longitude: float | None
    management_name: str
    department_name: str
    crew_name: str
    marker_color: str


@dataclass(frozen=True)
class CrewSummary:
    id: UUID
    name: str
    department_id: UUID
    department_name: str
    management_id: UUID
    management_name: str
    station_count: int


@dataclass(frozen=True)
class Page[T]:
    items: list[T]
    total: int


class OrganizationRepository(Protocol):
    def overview(self, principal: Principal, filters: ScopeFilter) -> StationCounts: ...

    def stations(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
        attention: Attention | None = None,
    ) -> Page[StationSummary]: ...

    def station(self, principal: Principal, station_id: UUID) -> StationSummary | None: ...

    def crews(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
    ) -> Page[CrewSummary]: ...


class ReadOrganization:
    def __init__(self, repository: OrganizationRepository) -> None:
        self._repository = repository

    @staticmethod
    def overview_permissions(principal: Principal):
        principal.require("organization.read")
        principal.require("station.read")
        principal.require("maintenance.read")
        principal.require("request.read")

    def overview(self, principal: Principal, filters: ScopeFilter) -> StationCounts:
        self.overview_permissions(principal)
        return self._repository.overview(principal, filters)

    def stations(self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
                 attention: Attention | None = None):
        principal.require("station.read")
        if attention:
            self.overview_permissions(principal)
        return self._repository.stations(principal, filters, limit, offset, attention)

    def station(self, principal: Principal, station_id: UUID):
        principal.require("station.read")
        return self._repository.station(principal, station_id)

    def crews(self, principal: Principal, filters: ScopeFilter, limit: int, offset: int):
        principal.require("organization.read")
        return self._repository.crews(principal, filters, limit, offset)
