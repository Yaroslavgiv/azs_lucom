from dataclasses import dataclass
from datetime import datetime
from typing import Literal, Protocol
from uuid import UUID

from azs.application.organization import Page
from azs.domain.access import AccessDenied, Principal


class EquipmentNotFound(Exception):
    pass


class EquipmentConflict(Exception):
    pass


@dataclass(frozen=True)
class Fields:
    category_id: UUID
    model: str
    quantity: int
    serial_number: str | None
    condition: str | None


@dataclass(frozen=True)
class EquipmentCard(Fields):
    id: UUID
    station_id: UUID
    category_name: str
    version: int
    updated_at: datetime
    updated_by: UUID | None


@dataclass(frozen=True)
class RecordEvent:
    id: UUID
    event_type: Literal["maintenance", "fault", "replacement"]
    note: str
    request_id: UUID | None
    maintenance_id: UUID | None


@dataclass(frozen=True)
class HistoryEntry:
    id: UUID
    equipment_id: UUID
    equipment_model: str
    actor_name: str | None
    occurred_at: datetime
    event_type: str
    details: dict
    request_id: UUID | None
    maintenance_id: UUID | None


class EquipmentRepository(Protocol):
    def items(
        self, actor: Principal, station: UUID, limit: int, offset: int
    ) -> Page[EquipmentCard]: ...
    def history(
        self, actor: Principal, station: UUID, item: UUID | None, limit: int, offset: int
    ) -> Page[HistoryEntry]: ...
    def save(
        self, actor: Principal, station: UUID, item: UUID, fields: Fields, expected: int | None
    ) -> EquipmentCard: ...
    def record(
        self, actor: Principal, station: UUID, item: UUID, event: RecordEvent
    ) -> HistoryEntry: ...


class RegisterEquipment:
    def __init__(self, repository: EquipmentRepository):
        self.repository = repository

    @staticmethod
    def _check(actor: Principal, *, write: bool = False):
        actor.require("station.read")
        actor.require("equipment.read")
        if actor.role not in {"manager", "specialist"}:
            raise AccessDenied()
        if write:
            actor.require("equipment.write")
            if actor.role != "specialist":
                raise AccessDenied()

    def items(self, actor: Principal, station: UUID, limit: int, offset: int):
        self._check(actor)
        return self.repository.items(actor, station, limit, offset)

    def history(self, actor: Principal, station: UUID, item: UUID | None, limit: int, offset: int):
        self._check(actor)
        return self.repository.history(actor, station, item, limit, offset)

    def save(
        self, actor: Principal, station: UUID, item: UUID, fields: Fields, expected: int | None
    ):
        self._check(actor, write=True)
        return self.repository.save(actor, station, item, fields, expected)

    def record(self, actor: Principal, station: UUID, item: UUID, event: RecordEvent):
        self._check(actor, write=True)
        if event.request_id:
            actor.require("request.read")
        if event.maintenance_id:
            actor.require("maintenance.read")
        return self.repository.record(actor, station, item, event)
