from dataclasses import dataclass
from typing import Protocol
from uuid import UUID

from azs.domain.access import Principal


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
    def stations(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
    ) -> Page[StationSummary]: ...

    def station(self, principal: Principal, station_id: UUID) -> StationSummary | None: ...

    def crews(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
    ) -> Page[CrewSummary]: ...


class ReadOrganization:
    def __init__(self, repository: OrganizationRepository) -> None:
        self._repository = repository

    def stations(self, principal: Principal, filters: ScopeFilter, limit: int, offset: int):
        principal.require("station.read")
        return self._repository.stations(principal, filters, limit, offset)

    def station(self, principal: Principal, station_id: UUID):
        principal.require("station.read")
        return self._repository.station(principal, station_id)

    def crews(self, principal: Principal, filters: ScopeFilter, limit: int, offset: int):
        principal.require("organization.read")
        return self._repository.crews(principal, filters, limit, offset)
