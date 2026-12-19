from fastapi import APIRouter, Depends, HTTPException
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer

from azs.application.access import Authenticate, AuthenticationFailed
from azs.domain.access import Principal


def access_router(authenticate: Authenticate | None) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["access"])
    bearer = HTTPBearer(auto_error=False)

    def current_principal(
        credentials: HTTPAuthorizationCredentials | None = Depends(bearer),
    ) -> Principal:
        if credentials is None or authenticate is None:
            raise HTTPException(401, headers={"WWW-Authenticate": "Bearer"})
        try:
            return authenticate.execute(credentials.credentials)
        except AuthenticationFailed:
            raise HTTPException(401, headers={"WWW-Authenticate": "Bearer"}) from None

    @router.get("/me")
    def profile(principal: Principal = Depends(current_principal)) -> dict:
        return {
            "id": str(principal.user_id),
            "role": principal.role,
            "permissions": sorted(principal.permissions),
        }

    return router
