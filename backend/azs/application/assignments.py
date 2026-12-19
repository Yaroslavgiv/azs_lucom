from dataclasses import dataclass
from datetime import datetime
from typing import Protocol
from uuid import UUID

from azs.domain.access import Principal


class AssignmentNotFound(Exception):
    """The assignment or target is not visible to this actor."""


class AssignmentConflict(Exception):
    """The assignment changed or outstanding work prevents a transfer."""


@dataclass(frozen=True)
class Assignment:
    id: UUID
    crew_id: UUID
    specialist_id: UUID | None
    starts_at: datetime
    ends_at: datetime | None
    crew_name: str
    specialist_name: str | None
    actor_id: UUID | None


@dataclass(frozen=True)
class AssignmentTarget:
    id: UUID
    display_name: str


@dataclass(frozen=True)
class Transfer:
    expected_assignment_id: UUID
    crew_id: UUID
    specialist_id: UUID


class AssignmentRepository(Protocol):
    def current(self, actor: Principal, station_id: UUID) -> Assignment: ...
    def history(self, actor: Principal, station_id: UUID) -> list[Assignment]: ...
    def specialists(self, actor: Principal, crew_id: UUID) -> list[AssignmentTarget]: ...
    def transfer(self, actor: Principal, station_id: UUID, command: Transfer) -> Assignment: ...


class ManageAssignments:
    def __init__(self, repository: AssignmentRepository) -> None:
        self._repository = repository

    def current(self, actor: Principal, station_id: UUID):
        actor.require("assignment.manage")
        return self._repository.current(actor, station_id)

    def history(self, actor: Principal, station_id: UUID):
        actor.require("assignment.manage")
        return self._repository.history(actor, station_id)

    def specialists(self, actor: Principal, crew_id: UUID):
        actor.require("assignment.manage")
        return self._repository.specialists(actor, crew_id)

    def transfer(self, actor: Principal, station_id: UUID, command: Transfer):
        actor.require("assignment.manage")
        return self._repository.transfer(actor, station_id, command)
