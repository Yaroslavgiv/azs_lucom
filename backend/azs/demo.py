"""Populate a disposable local lab with an assigned station for two existing test accounts."""

import argparse
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.infrastructure.config import Settings
from azs.infrastructure.database import build_engine
from azs.infrastructure.maintenance import SqlAlchemyMaintenanceRepository
from azs.infrastructure.models import (
    Crew,
    CrewMember,
    Department,
    Management,
    ReferenceValue,
    Region,
    Station,
    StationAssignment,
    User,
    UserScope,
)

CODE = "AZS_DEMO_V1"


def populate(engine: Engine, manager: UUID, specialist: UUID) -> None:
    with Session(engine) as session, session.begin():

        def account(subject: UUID, role: str):
            row = session.scalar(
                select(User)
                .where(
                    User.identity_subject == str(subject),
                    User.role_code == role,
                    User.status == "approved",
                )
                .with_for_update()
            )
            if row is None:
                raise ValueError(f"Approved test {role} required")
            return row.id

        head, tech = account(manager, "manager"), account(specialist, "specialist")
        if session.scalar(select(Management.id).where(Management.code == CODE)):
            raise ValueError("This lab has already been initialized")
        region = Region(code=CODE, name="Учебный регион")
        org = Management(code=CODE, name="Учебное управление")
        category = ReferenceValue(kind="request_category", code=CODE, name="Тестовая проверка")
        equipment = ReferenceValue(kind="equipment", code=CODE, name="Учебный насос")
        session.add_all([region, org, category, equipment])
        session.flush()
        dept = Department(management_id=org.id, code=CODE, name="Учебный отдел")
        session.add(dept)
        session.flush()
        crew = Crew(department_id=dept.id, code=CODE, name="Бригада 1")
        station = Station(
            number=CODE,
            name="Учебная АЗС",
            address="Синтетический объект",
            region_id=region.id,
            latitude=50.0,
            longitude=40.0,
        )
        session.add_all([crew, station])
        session.flush()
        session.add_all(
            [
                UserScope(user_id=head, department_id=dept.id),
                CrewMember(user_id=tech, crew_id=crew.id),
                StationAssignment(
                    station_id=station.id, crew_id=crew.id, specialist_id=tech, starts_at=func.now()
                ),
            ]
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manager", type=UUID, required=True)
    parser.add_argument("--specialist", type=UUID, required=True)
    args = parser.parse_args()
    settings = Settings()
    if (
        settings.environment != "development"
        or settings.oidc_issuer != "https://keycloak.azs.test:8443/realms/azs-local"
    ):
        parser.error("Use only with the isolated local Keycloak Compose configuration")
    engine = build_engine(settings)
    try:
        if (engine.url.host, engine.url.database) != ("db", "azs"):
            parser.error("Local Compose database required")
        populate(engine, args.manager, args.specialist)
        SqlAlchemyMaintenanceRepository(engine, ZoneInfo(settings.business_timezone)).rollover()
    finally:
        engine.dispose()


if __name__ == "__main__":
    main()
