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
            "0002_access_permissions"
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
        assert principal.permissions == frozenset({"profile.read"})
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
