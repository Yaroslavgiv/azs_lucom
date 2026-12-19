from dataclasses import dataclass
from typing import Literal, Protocol
from uuid import UUID

from azs.domain.access import Principal


class StationConflict(Exception):
    pass


class StationNotFound(Exception):
    pass


@dataclass(frozen=True)
class StationFields:
    number: str
    name: str
    address: str
    latitude: float
    longitude: float
    region_id: UUID
    manager_contact: str | None
    input_method: Literal["coordinates", "address"]


@dataclass(frozen=True)
class NewStation:
    fields: StationFields
    crew_id: UUID
    specialist_id: UUID


@dataclass(frozen=True)
class StationCard:
    id: UUID
    number: str
    name: str
    address: str | None
    latitude: float | None
    longitude: float | None
    region_id: UUID
    region_name: str
    manager_contact: str | None
    version: int
    crew_id: UUID
    specialist_id: UUID | None
    active: bool


@dataclass(frozen=True)
class RegionOption:
    id: UUID
    name: str


class StationRepository(Protocol):
    def card(self, actor: Principal, station_id: UUID) -> StationCard: ...
    def regions(self, actor: Principal) -> list[RegionOption]: ...
    def create(self, actor: Principal, command: NewStation) -> StationCard: ...
    def update(self, actor: Principal, station_id: UUID, fields: StationFields,
               expected_version: int) -> StationCard: ...
    def archive(self, actor: Principal, station_id: UUID, expected_version: int) -> None: ...


class ManageStations:
    def __init__(self, repository: StationRepository) -> None:
        self._repository = repository

    def card(self, actor: Principal, station_id: UUID) -> StationCard:
        actor.require("station.read")
        return self._repository.card(actor, station_id)

    def regions(self, actor: Principal) -> list[RegionOption]:
        actor.require("station.manage")
        return self._repository.regions(actor)

    def create(self, actor: Principal, command: NewStation) -> StationCard:
        actor.require("station.manage")
        return self._repository.create(actor, command)

    def update(self, actor: Principal, station_id: UUID, fields: StationFields,
               expected_version: int) -> StationCard:
        actor.require("station.manage")
        return self._repository.update(actor, station_id, fields, expected_version)

    def archive(self, actor: Principal, station_id: UUID, expected_version: int) -> None:
        actor.require("station.manage")
        self._repository.archive(actor, station_id, expected_version)
