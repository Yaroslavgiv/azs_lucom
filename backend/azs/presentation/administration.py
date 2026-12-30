from collections.abc import Callable
from datetime import date
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, ConfigDict, Field, StringConstraints

from azs.application.administration import (
    Administration,
    AdministrationConflict,
    AdministrationNotFound,
    ContractTerms,
    ContractView,
    ReferenceChange,
    ReferenceCreate,
    ReferenceSummary,
    RoleCode,
    UserChange,
    UserStatus,
    UserSummary,
)
from azs.domain.access import AccessDenied, Principal
from azs.presentation.access import require_permission

Code = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=80,
                                        pattern=r"^[a-zA-Z0-9_.-]+$")]
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=250)]


class UserPage(BaseModel):
    items: list[UserSummary]
    total: int


class ReferencePage(BaseModel):
    items: list[ReferenceSummary]
    total: int


class UserChangeBody(BaseModel):
    role: RoleCode
    status: UserStatus
    expected_version: int = Field(ge=1)


class ReferenceCreateBody(BaseModel):
    kind: Code
    code: Code
    name: Name


class ReferenceChangeBody(BaseModel):
    name: Name
    expected_version: int = Field(ge=1)


class ContractBody(BaseModel):
    model_config = ConfigDict(extra="forbid")
    contract_version: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=100)]
    effective_from: date
    duration_minutes: int = Field(strict=True, gt=0, le=2147483647)
    critical: bool = Field(strict=True)
    calendar: Literal["continuous"]
    start: Literal["created_at"]


class ContractPage(BaseModel):
    items: list[ContractView]
    total: int


class ArchiveBody(BaseModel):
    expected_version: int = Field(ge=1)


def _execute(action):
    try:
        return action()
    except AccessDenied:
        raise HTTPException(403) from None
    except AdministrationNotFound:
        raise HTTPException(404) from None
    except AdministrationConflict:
        raise HTTPException(409) from None


def administration_router(admin: Administration, current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["administration"])
    users_access = require_permission("user.manage", current_principal)
    read_access = require_permission("reference.read", current_principal)
    write_access = require_permission("reference.manage", current_principal)

    @router.get("/admin/users", response_model=UserPage)
    def users(
        actor: Annotated[Principal, Depends(users_access)],
        limit: Annotated[int, Query(ge=1, le=100)] = 100,
        offset: Annotated[int, Query(ge=0)] = 0,
    ):
        page = _execute(lambda: admin.users(actor, limit, offset))
        return UserPage(items=page.items, total=page.total)

    @router.patch("/admin/users/{user_id}", response_model=UserSummary)
    def update_user(user_id: UUID, body: UserChangeBody,
                    actor: Annotated[Principal, Depends(users_access)]):
        return _execute(lambda: admin.update_user(actor, user_id, UserChange(**body.model_dump())))

    @router.get("/references", response_model=ReferencePage)
    def references(
        actor: Annotated[Principal, Depends(read_access)], kind: Code | None = None,
        limit: Annotated[int, Query(ge=1, le=100)] = 100,
        offset: Annotated[int, Query(ge=0)] = 0,
    ):
        page = _execute(lambda: admin.references(actor, kind, limit, offset))
        return ReferencePage(items=page.items, total=page.total)

    @router.post("/admin/references", response_model=ReferenceSummary)
    def create_reference(body: ReferenceCreateBody, actor: Annotated[Principal, Depends(write_access)]):
        return _execute(lambda: admin.create_reference(actor, ReferenceCreate(**body.model_dump())))

    @router.post("/admin/references/{reference_id}/revision", response_model=ReferenceSummary)
    def revise_reference(reference_id: UUID, body: ReferenceChangeBody,
                         actor: Annotated[Principal, Depends(write_access)]):
        return _execute(lambda: admin.revise_reference(
            actor, reference_id, ReferenceChange(**body.model_dump())
        ))

    @router.post("/admin/references/{reference_id}/archive", response_model=ReferenceSummary)
    def archive_reference(reference_id: UUID, body: ArchiveBody,
                          actor: Annotated[Principal, Depends(write_access)]):
        return _execute(lambda: admin.archive_reference(actor, reference_id, body.expected_version))

    @router.get("/admin/references/{category_id}/contracts", response_model=ContractPage)
    def contracts(category_id: UUID, actor: Annotated[Principal, Depends(write_access)],
                  limit: Annotated[int, Query(ge=1, le=100)] = 50,
                  offset: Annotated[int, Query(ge=0)] = 0):
        page = _execute(lambda: admin.contracts(actor, category_id, limit, offset))
        return ContractPage(items=page.items, total=page.total)

    @router.post("/admin/references/{category_id}/contracts", response_model=ContractView, status_code=201)
    def publish(category_id: UUID, body: ContractBody, actor: Annotated[Principal, Depends(write_access)]):
        terms = ContractTerms(**body.model_dump(exclude={"calendar", "start"}))
        return _execute(lambda: admin.publish(actor, category_id, terms))

    return router
