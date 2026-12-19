import os
from datetime import UTC, date, datetime
from uuid import uuid4

import pytest
from alembic import command
from alembic.config import Config
from sqlalchemy import inspect, select, text, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session
from sqlalchemy.orm.exc import StaleDataError

from azs.infrastructure.config import Settings
from azs.infrastructure.database import build_engine
from azs.infrastructure.models import (
    Base,
    Crew,
    Department,
    Equipment,
    Maintenance,
    Management,
    ReferenceValue,
    Region,
    Role,
    Station,
    StationAssignment,
    User,
    UserScope,
)


@pytest.fixture(scope="module")
def engine():
    url = os.getenv("AZS_TEST_DATABASE_URL")
    if not url:
        pytest.skip("Dedicated PostgreSQL test database required")
    settings = Settings(database_url=url, environment="test")
    from sqlalchemy.engine import make_url

    # Never perform destructive migration tests against a non-test database.
    if not make_url(url).database.endswith("_test"):
        pytest.fail("Migration tests require a database ending in _test")
    instance = build_engine(settings)
    assert set(inspect(instance).get_table_names()) <= {"alembic_version"}, "Test database must be empty"
    with pytest.MonkeyPatch.context() as monkeypatch:
        monkeypatch.setenv("AZS_DATABASE_URL", url)
        config = Config("alembic.ini")
        command.upgrade(config, "head")
        try:
            yield instance
        finally:
            command.downgrade(config, "base")
            assert set(inspect(instance).get_table_names()) <= {"alembic_version"}
            command.upgrade(config, "head")
            command.check(config)
            assert "stations" in inspect(instance).get_table_names()
            command.downgrade(config, "base")
            instance.dispose()


def test_schema_and_roles(engine):
    assert set(Base.metadata.tables) <= set(inspect(engine).get_table_names())
    with Session(engine) as session:
        assert set(session.scalars(select(Role.code))) == {"specialist", "manager", "admin"}
        assert session.execute(text("SELECT version_num FROM alembic_version")).scalar_one() == (
            "0003_organization_permissions"
        )


@pytest.fixture
def graph(engine):
    with Session(engine) as session:
        tag = uuid4().hex
        region = Region(code=tag, name="Test")
        management = Management(code=tag, name="Test")
        session.add_all([region, management])
        session.flush()
        department = Department(management_id=management.id, code=tag, name="Test")
        session.add(department)
        session.flush()
        crew = Crew(department_id=department.id, code=tag, name="Test")
        user = User(identity_subject=tag, display_name="Test", role_code="specialist")
        station = Station(number=tag, name="Test", address="Synthetic", region_id=region.id)
        reference = ReferenceValue(kind="equipment", code=tag, name="Test")
        session.add_all([crew, user, station, reference])
        session.flush()
        yield session, station, crew, user, reference
        session.rollback()


def assert_rejected(session, row):
    with pytest.raises(IntegrityError), session.begin_nested():
        session.add(row)
        session.flush()


def test_station_coordinate_and_foreign_key_constraints(graph):
    session, station, _, _, _ = graph
    assert_rejected(session, Station(
        number=uuid4().hex, name="Bad", region_id=station.region_id,
        latitude=91, longitude=30,
    ))
    assert_rejected(session, Station(
        number=uuid4().hex, name="Bad", address="Test", region_id=uuid4(),
    ))
    assert_rejected(session, Station(
        number=station.number, name="Duplicate", address="Test",
        region_id=station.region_id,
    ))


def test_month_unique_and_completion(graph):
    session, station, _, _, _ = graph
    session.add(Maintenance(station_id=station.id, period_month=date(2027, 1, 1)))
    session.flush()
    assert_rejected(session, Maintenance(station_id=station.id, period_month=date(2027, 1, 1)))
    assert_rejected(session, Maintenance(station_id=station.id, period_month=date(2027, 1, 2)))
    assert_rejected(session, Maintenance(
        station_id=station.id, period_month=date(2027, 2, 1), status="completed",
    ))


def test_assignment_overlap_and_station_match(graph):
    session, station, crew, user, _ = graph
    start = datetime(2027, 1, 1, tzinfo=UTC)
    assignment = StationAssignment(
        station_id=station.id, crew_id=crew.id, specialist_id=user.id, starts_at=start,
    )
    session.add(assignment)
    session.flush()
    assert_rejected(session, StationAssignment(
        station_id=station.id, crew_id=crew.id, starts_at=start,
    ))
    other = Station(
        number=uuid4().hex, name="Other", address="Synthetic", region_id=station.region_id,
    )
    session.add(other)
    session.flush()
    assert_rejected(session, Maintenance(
        station_id=other.id, assignment_id=assignment.id, period_month=date(2027, 1, 1),
    ))


def test_scope_and_quantity_constraints(graph):
    session, station, _, user, reference = graph
    assert_rejected(session, UserScope(user_id=user.id))
    assert_rejected(session, Equipment(
        station_id=station.id, category_id=reference.id, model="Test", quantity=0,
    ))


def test_orm_version_detects_stale_update(engine):
    with Session(engine) as first, Session(engine) as second:
        region = Region(code=uuid4().hex, name="Original")
        first.add(region)
        first.commit()
        copy = second.get(Region, region.id)
        region.name = "First"
        first.commit()
        copy.name = "Stale"
        with pytest.raises(StaleDataError):
            second.commit()
        second.rollback()
        first.delete(region)
        first.commit()



def test_version_constraint_rejects_direct_sql(graph):
    session, station, _, _, _ = graph
    with pytest.raises(IntegrityError), session.begin_nested():
        session.execute(update(Station).where(Station.id == station.id).values(version=0))


def test_frozen_schema_matches_orm():
    from sqlalchemy.dialects.postgresql import dialect
    from sqlalchemy.schema import CreateIndex, CreateTable

    from migrations.schema_v1 import Base as FrozenBase

    assert set(FrozenBase.metadata.tables) == set(Base.metadata.tables)
    pg = dialect()
    for name, table in Base.metadata.tables.items():
        frozen = FrozenBase.metadata.tables[name]
        assert str(CreateTable(table).compile(dialect=pg)) == str(
            CreateTable(frozen).compile(dialect=pg)
        )
        assert {str(CreateIndex(index).compile(dialect=pg)) for index in table.indexes} == {
            str(CreateIndex(index).compile(dialect=pg)) for index in frozen.indexes
        }


def test_database_role_scope_and_revocation(engine):
    from azs.application.access import VerifiedIdentity
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository

    subject = uuid4().hex
    issuer = "https://local.test/realms/test"
    repository = SqlAlchemyPrincipalRepository(engine, issuer)
    with Session(engine) as session:
        management = Management(code=subject, name="Synthetic")
        user = User(identity_subject=subject, role_code="manager",
                    display_name="Synthetic", status="approved")
        session.add_all([management, user])
        session.flush()
        user_id, management_id = user.id, management.id
        scope = UserScope(user_id=user_id, management_id=management_id)
        session.add(scope)
        session.commit()
        scope_id = scope.id
    try:
        assert repository.find(VerifiedIdentity("wrong", subject)) is None
        principal = repository.find(VerifiedIdentity(issuer, subject))
        assert principal.role == "manager"
        assert principal.permissions == frozenset({"profile.read", "organization.read", "station.read"})
        assert principal.management_ids == frozenset({management_id})
        with Session(engine) as session:
            user = session.get(User, user_id)
            user.status = "disabled"
            session.commit()
        assert repository.find(VerifiedIdentity(issuer, subject)) is None
    finally:
        with Session(engine) as session:
            session.delete(session.get(UserScope, scope_id))
            session.delete(session.get(User, user_id))
            session.delete(session.get(Management, management_id))
            session.commit()


def test_organization_scope_api(engine):
    from datetime import timedelta

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.organization import ReadOrganization
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.models import CrewMember
    from azs.infrastructure.organization import SqlAlchemyOrganizationRepository
    from azs.presentation.access import principal_dependency
    from azs.presentation.organization import organization_router

    issuer = "https://local.test/realms/test"
    tag = uuid4().hex

    class Verifier:
        def verify(self, token: str):
            return VerifiedIdentity(issuer, f"{tag}-{token}", "2")

    with Session(engine) as session:
        users = {
            label: User(identity_subject=f"{tag}-{label}", display_name=label,
                        role_code=role, status="approved")
            for label, role in (("management", "manager"), ("department", "manager"),
                                ("other", "manager"), ("specialist", "specialist"),
                                ("admin", "admin"), ("unscoped", "manager"))
        }
        region = Region(code=tag, name="Synthetic")
        m1 = Management(code=f"{tag}-1", name="Synthetic 1")
        m2 = Management(code=f"{tag}-2", name="Synthetic 2")
        session.add_all([region, m1, m2, *users.values()])
        session.flush()
        departments = [
            Department(management_id=m.id, code=str(i), name=f"Synthetic {i}")
            for i, m in enumerate([m1, m1, m2])
        ]
        session.add_all(departments)
        session.flush()
        crews = [
            Crew(department_id=d.id, code=str(i), name=f"Crew {i}")
            for i, d in enumerate([*departments, departments[0]])
        ]
        session.add_all(crews)
        session.flush()
        session.add_all([
            UserScope(user_id=users["management"].id, management_id=m1.id),
            UserScope(user_id=users["department"].id, department_id=departments[0].id),
            UserScope(user_id=users["other"].id, management_id=m2.id),
            CrewMember(user_id=users["specialist"].id, crew_id=crews[0].id),
        ])
        stations = [
            Station(number=f"{tag}-{i}", name=f"Station {i}", address="Synthetic",
                    region_id=region.id)
            for i in range(5)
        ]
        session.add_all(stations)
        session.flush()
        now = datetime.now(UTC)
        for i in range(3):
            session.add(StationAssignment(
                station_id=stations[i].id, crew_id=crews[i].id,
                specialist_id=users["specialist"].id if i == 0 else None,
                starts_at=now - timedelta(days=1),
            ))
        session.add(StationAssignment(
            station_id=stations[3].id, crew_id=crews[0].id,
            starts_at=now - timedelta(days=2), ends_at=now - timedelta(days=1),
        ))
        ids = [str(x.id) for x in stations]
        foreign_crew = str(crews[2].id)
        own_crew = str(crews[0].id)
        user_id = users["specialist"].id
        session.commit()

    app = FastAPI()
    auth = Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    app.include_router(organization_router(
        ReadOrganization(SqlAlchemyOrganizationRepository(engine)), principal_dependency(auth)
    ))

    def headers(role):
        return {"Authorization": f"Bearer {role}"}

    with TestClient(app) as client:
        for role, expected in {
            "management": ids[:2], "department": ids[:1], "other": ids[2:3],
            "specialist": ids[:1], "unscoped": [],
        }.items():
            response = client.get("/api/v1/stations", headers=headers(role))
            assert response.status_code == 200
            assert {x["id"] for x in response.json()["items"]} == set(expected)
            assert response.json()["total"] == len(expected)
        assert client.get("/api/v1/stations", headers=headers("admin")).status_code == 403
        assert client.get("/api/v1/stations").status_code == 401
        assert client.get(f"/api/v1/stations/{ids[2]}",
                          headers=headers("management")).status_code == 404
        assert client.get(f"/api/v1/stations/{ids[0]}",
                          headers=headers("specialist")).status_code == 200
        assert client.get(f"/api/v1/stations?crew_id={foreign_crew}",
                          headers=headers("management")).json() == {"items": [], "total": 0}
        assert client.get(f"/api/v1/stations?crew_id={own_crew}",
                          headers=headers("management")).json()["total"] == 1
        crew_page = client.get("/api/v1/organization/crews",
                               headers=headers("management")).json()
        assert crew_page["total"] == 3
        assert sorted(x["station_count"] for x in crew_page["items"]) == [0, 1, 1]
        assert client.get("/api/v1/organization/crews",
                          headers=headers("specialist")).status_code == 403
        # Removing scope/membership revokes access without a new token.
        with Session(engine) as session:
            membership = session.scalar(select(CrewMember).where(CrewMember.user_id == user_id))
            membership.active = False
            session.commit()
        assert client.get("/api/v1/stations", headers=headers("specialist")).json()["total"] == 0
