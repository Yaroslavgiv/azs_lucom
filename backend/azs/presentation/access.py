from collections.abc import Callable
from typing import Annotated, Literal
from uuid import UUID

from fastapi import APIRouter, Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from pydantic import BaseModel

from azs.application.access import Authenticate, AuthenticationFailed, MfaRequired
from azs.domain.access import AccessDenied, Principal


class ProfileResponse(BaseModel):
    id: UUID
    role: Literal["specialist", "manager", "admin"]
    permissions: list[str]
    management_ids: list[UUID]
    department_ids: list[UUID]


def principal_dependency(authenticate: Authenticate | None) -> Callable:
    bearer = HTTPBearer(auto_error=False)

    def current_principal(
        credentials: Annotated[HTTPAuthorizationCredentials | None, Depends(bearer)],
    ) -> Principal:
        if credentials is None or authenticate is None:
            raise HTTPException(401, headers={"WWW-Authenticate": "Bearer"})
        try:
            return authenticate.execute(credentials.credentials)
        except AuthenticationFailed:
            raise HTTPException(401, headers={"WWW-Authenticate": "Bearer"}) from None
        except MfaRequired:
            raise HTTPException(403, headers={"X-AZS-MFA-Required": "true"}) from None

    return current_principal


def require_permission(permission: str, current_principal: Callable) -> Callable:
    def authorized(principal: Annotated[Principal, Depends(current_principal)]) -> Principal:
        try:
            principal.require(permission)
        except AccessDenied:
            raise HTTPException(403) from None
        return principal

    return authorized


def access_router(current_principal: Callable) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["access"])

    @router.get("/me", response_model=ProfileResponse)
    def profile(
        principal: Annotated[Principal, Depends(require_permission("profile.read", current_principal))],
    ) -> ProfileResponse:
        return ProfileResponse(
            id=principal.user_id,
            role=principal.role,
            permissions=sorted(principal.permissions),
            management_ids=sorted(principal.management_ids),
            department_ids=sorted(principal.department_ids),
        )

    return router
