import asyncio
import logging
from contextlib import asynccontextmanager
from traceback import walk_tb
from uuid import uuid4
from zoneinfo import ZoneInfo

from fastapi import FastAPI, Request
from fastapi.responses import JSONResponse
from sqlalchemy.exc import SQLAlchemyError
from starlette.middleware.cors import CORSMiddleware

from azs.application.access import Authenticate
from azs.application.administration import Administration
from azs.application.assignments import ManageAssignments
from azs.application.equipment import RegisterEquipment
from azs.application.health import CheckReadiness, DatabaseProbe
from azs.application.maintenance import ManageMaintenance
from azs.application.organization import ReadOrganization
from azs.application.reports import ReadReports
from azs.application.requests import ManageRequests
from azs.application.stations import ManageStations
from azs.infrastructure.access import SqlAlchemyPrincipalRepository
from azs.infrastructure.administration import SqlAlchemyAdministrationRepository
from azs.infrastructure.assignments import SqlAlchemyAssignmentRepository
from azs.infrastructure.config import Settings
from azs.infrastructure.database import SqlAlchemyDatabaseProbe, build_engine
from azs.infrastructure.equipment import SqlEquipmentRepository
from azs.infrastructure.maintenance import SqlAlchemyMaintenanceRepository
from azs.infrastructure.oidc import OidcVerifier
from azs.infrastructure.organization import SqlAlchemyOrganizationRepository
from azs.infrastructure.reports import SqlReportRepository
from azs.infrastructure.requests import SqlAlchemyRequestRepository
from azs.infrastructure.stations import SqlAlchemyStationRepository
from azs.presentation.access import access_router, principal_dependency
from azs.presentation.administration import administration_router
from azs.presentation.api import health_router, install_error_handlers
from azs.presentation.assignments import assignment_router
from azs.presentation.equipment import equipment_router
from azs.presentation.maintenance import maintenance_router
from azs.presentation.organization import organization_router
from azs.presentation.reports import report_router
from azs.presentation.requests import request_router
from azs.presentation.stations import station_router

logger = logging.getLogger(__name__)


def create_app(settings: Settings | None = None, probe: DatabaseProbe | None = None) -> FastAPI:
    config = settings or Settings()
    engine = None if probe is not None else build_engine(config)
    if probe is None:
        assert engine is not None
        probe = SqlAlchemyDatabaseProbe(engine)

    zone = ZoneInfo(config.business_timezone)
    maintenance = SqlAlchemyMaintenanceRepository(engine, zone) if engine is not None else None
    stop = asyncio.Event()

    async def run_cycles():
        while not stop.is_set():
            try:
                opened, _ = await asyncio.to_thread(maintenance.rollover)
                if opened == 1000:
                    continue
            except SQLAlchemyError as error:
                logger.error("maintenance rollover failed type=%s", type(error).__name__)
            try:
                await asyncio.wait_for(stop.wait(), timeout=60)
            except TimeoutError:
                pass

    @asynccontextmanager
    async def lifespan(_: FastAPI):
        task = None
        if maintenance and config.maintenance_scheduler and config.oidc_issuer:
            task = asyncio.create_task(run_cycles())
        try:
            yield
        finally:
            if task:
                stop.set()
                await task
            if engine is not None:
                engine.dispose()

    docs = config.docs_enabled and config.environment in {"development", "test"}
    app = FastAPI(
        title="AZS API",
        version="0.1.0",
        docs_url="/docs" if docs else None,
        redoc_url=None,
        openapi_url="/openapi.json" if docs else None,
        lifespan=lifespan,
    )
    install_error_handlers(app)

    @app.middleware("http")
    async def correlation(request: Request, call_next):
        correlation_id = str(uuid4())
        request.state.correlation_id = correlation_id
        try:
            response = await call_next(request)
        except Exception as error:
            # At the HTTP boundary, redact exception values and chained errors.
            # Preserve function/line locations, not traceback source or local values.
            locations = " > ".join(
                f"{frame.f_code.co_name}:{line}"
                for frame, line in walk_tb(error.__traceback__)
            )
            logger.error(
                "request failed correlation_id=%s type=%s locations=%s",
                correlation_id,
                type(error).__name__,
                locations,
                exc_info=(RuntimeError, RuntimeError("request failed"), None),
            )
            response = JSONResponse(
                status_code=500,
                content={"code": "internal_error", "correlation_id": correlation_id},
            )
        response.headers["X-Correlation-ID"] = correlation_id
        response.headers["Cache-Control"] = "no-store"
        return response

    if config.web_origin:
        app.add_middleware(
            CORSMiddleware,
            allow_origins=[config.web_origin],
            allow_methods=["GET", "POST", "PATCH", "OPTIONS"],
            allow_headers=["Authorization", "Content-Type"],
            allow_credentials=False,
        )

    app.include_router(health_router(CheckReadiness(probe)))
    authenticate = None
    if config.oidc_issuer and config.oidc_client_secret and engine is not None:
        issuer = config.oidc_issuer.rstrip("/")
        authenticate = Authenticate(
            OidcVerifier(
                issuer, config.oidc_audience, config.oidc_client_id,
                config.oidc_client_secret.get_secret_value(),
                authorized_party=config.oidc_authorized_party, ca_file=config.oidc_ca_file,
                web_enabled=bool(config.web_origin),
            ),
            SqlAlchemyPrincipalRepository(engine, issuer),
        )
    current_principal = principal_dependency(authenticate)
    app.include_router(access_router(current_principal))
    if engine is not None:
        app.include_router(report_router(ReadReports(SqlReportRepository(engine, zone)), current_principal))
        app.include_router(equipment_router(
            RegisterEquipment(SqlEquipmentRepository(engine)), current_principal
        ))
        app.include_router(maintenance_router(ManageMaintenance(maintenance), current_principal))
        app.include_router(organization_router(
            ReadOrganization(SqlAlchemyOrganizationRepository(engine, zone)), current_principal
        ))
        app.include_router(assignment_router(
            ManageAssignments(SqlAlchemyAssignmentRepository(engine)), current_principal
        ))
        app.include_router(administration_router(
            Administration(SqlAlchemyAdministrationRepository(engine, zone)), current_principal
        ))
        app.include_router(station_router(
            ManageStations(SqlAlchemyStationRepository(engine)), current_principal
        ))
        app.include_router(request_router(
            ManageRequests(SqlAlchemyRequestRepository(engine, zone)), current_principal
        ))
    return app

