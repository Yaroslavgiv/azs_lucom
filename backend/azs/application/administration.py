from dataclasses import dataclass
from datetime import date
from typing import Literal, Protocol
from uuid import UUID

from azs.application.organization import Page
from azs.domain.access import AccessDenied, Principal

RoleCode = Literal["specialist", "manager", "admin"]
UserStatus = Literal["pending", "approved", "rejected", "disabled"]


class AdministrationNotFound(Exception):
    pass


class AdministrationConflict(Exception):
    pass


@dataclass(frozen=True)
class UserSummary:
    id: UUID
    display_name: str
    role: RoleCode
    status: UserStatus
    version: int


@dataclass(frozen=True)
class UserChange:
    role: RoleCode
    status: UserStatus
    expected_version: int


@dataclass(frozen=True)
class ReferenceSummary:
    id: UUID
    kind: str
    code: str
    name: str
    revision: int
    active: bool
    version: int


@dataclass(frozen=True)
class ReferenceCreate:
    kind: str
    code: str
    name: str


@dataclass(frozen=True)
class ReferenceChange:
    name: str
    expected_version: int


@dataclass(frozen=True)
class ContractTerms:
    contract_version: str
    effective_from: date
    duration_minutes: int
    critical: bool


@dataclass(frozen=True)
class ContractView(ContractTerms):
    id: UUID
    effective_to: date | None


class AdministrationRepository(Protocol):
    def contracts(self, category_id: UUID, limit: int, offset: int) -> Page[ContractView]: ...
    def publish(self, actor: Principal, category_id: UUID, terms: ContractTerms) -> ContractView: ...
    def users(self, actor: Principal, limit: int, offset: int) -> Page[UserSummary]: ...
    def update_user(self, actor: Principal, user_id: UUID, change: UserChange) -> UserSummary: ...
    def references(
        self, actor: Principal, kind: str | None, limit: int, offset: int,
    ) -> Page[ReferenceSummary]: ...
    def create_reference(self, actor: Principal, command: ReferenceCreate) -> ReferenceSummary: ...
    def revise_reference(
        self, actor: Principal, reference_id: UUID, change: ReferenceChange,
    ) -> ReferenceSummary: ...
    def archive_reference(
        self, actor: Principal, reference_id: UUID, expected_version: int,
    ) -> ReferenceSummary: ...


class Administration:
    def __init__(self, repository: AdministrationRepository) -> None:
        self._repository = repository

    def users(self, actor: Principal, limit: int, offset: int):
        actor.require("user.manage")
        return self._repository.users(actor, limit, offset)

    def update_user(self, actor: Principal, user_id: UUID, change: UserChange):
        actor.require("user.manage")
        return self._repository.update_user(actor, user_id, change)

    def references(self, actor: Principal, kind: str | None, limit: int, offset: int):
        actor.require("reference.read")
        return self._repository.references(actor, kind, limit, offset)

    def create_reference(self, actor: Principal, command: ReferenceCreate):
        actor.require("reference.manage")
        return self._repository.create_reference(actor, command)

    def revise_reference(self, actor: Principal, reference_id: UUID, change: ReferenceChange):
        actor.require("reference.manage")
        return self._repository.revise_reference(actor, reference_id, change)

    def archive_reference(self, actor: Principal, reference_id: UUID, expected_version: int):
        actor.require("reference.manage")
        return self._repository.archive_reference(actor, reference_id, expected_version)

    def contracts(self, actor: Principal, category_id: UUID, limit: int, offset: int):
        actor.require("reference.manage")
        if actor.role != "admin":
            raise AccessDenied()
        return self._repository.contracts(category_id, limit, offset)

    def publish(self, actor: Principal, category_id: UUID, terms: ContractTerms):
        actor.require("reference.manage")
        if actor.role != "admin":
            raise AccessDenied()
        return self._repository.publish(actor, category_id, terms)
