from fastapi import APIRouter, FastAPI, Request, Response
from pydantic import BaseModel

from azs.application.health import CheckReadiness
from azs.domain.health import ServiceStatus


class HealthResponse(BaseModel):
    status: ServiceStatus


def health_router(check_readiness: CheckReadiness) -> APIRouter:
    router = APIRouter(prefix="/api/v1", tags=["health"])

    @router.get("/health/live", response_model=HealthResponse)
    def live() -> HealthResponse:
        return HealthResponse(status=ServiceStatus.OK)

    @router.get(
        "/health/ready",
        response_model=HealthResponse,
        responses={503: {"model": HealthResponse, "description": "Dependency unavailable"}},
    )
    def ready(response: Response) -> HealthResponse:
        result = check_readiness.execute()
        if result.status == ServiceStatus.UNAVAILABLE:
            response.status_code = 503
        return HealthResponse(status=result.status)

    return router


class ErrorResponse(BaseModel):
    code: str
    correlation_id: str


def install_error_handlers(app: FastAPI) -> None:
    from fastapi.exceptions import RequestValidationError
    from fastapi.responses import JSONResponse
    from starlette.exceptions import HTTPException

    @app.exception_handler(RequestValidationError)
    async def validation_error(request: Request, _: RequestValidationError) -> JSONResponse:
        return JSONResponse(
            status_code=422,
            content=ErrorResponse(
                code="validation_error", correlation_id=request.state.correlation_id
            ).model_dump(),
        )

    @app.exception_handler(HTTPException)
    async def http_error(request: Request, error: HTTPException) -> JSONResponse:
        return JSONResponse(
            status_code=error.status_code,
            headers=error.headers,
            content=ErrorResponse(
                code=f"http_{error.status_code}", correlation_id=request.state.correlation_id
            ).model_dump(),
        )
