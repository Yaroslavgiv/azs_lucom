import os
from datetime import UTC, date, datetime
from uuid import UUID, uuid4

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
            "0009_equipment"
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

    assert set(Base.metadata.tables) == set(FrozenBase.metadata.tables) | {"request_commands"}
    receipt = Base.metadata.tables["request_commands"]
    assert set(receipt.columns.keys()) == {"id", "actor_id", "request_id", "payload_hash", "created_at"}
    assert tuple(receipt.primary_key.columns.keys()) == ("id",)
    pg = dialect()
    for name, frozen in FrozenBase.metadata.tables.items():
        table = Base.metadata.tables[name]
        ddl = str(CreateTable(table).compile(dialect=pg))
        if name in {"requests", "request_status_history"}:
            assert "'assignment_exception'" in ddl
            ddl = ddl.replace(",'assignment_exception'", "")
        assert ddl == str(CreateTable(frozen).compile(dialect=pg))
        expected = {str(CreateIndex(index).compile(dialect=pg)) for index in frozen.indexes}
        if name == "equipment_history":
            expected.add(
                "CREATE INDEX ix_equipment_station_time ON equipment_history (station_id, occurred_at)"
            )
        assert {str(CreateIndex(index).compile(dialect=pg)) for index in table.indexes} == expected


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
        assert principal.permissions == frozenset({"profile.read", "organization.read", "station.read", "assignment.manage", "reference.read", "station.manage", "request.read", "request.create", "request.act", "maintenance.read", "equipment.read"})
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


def test_assignment_transfer_atomic_history_and_policy(engine):
    from datetime import timedelta

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.assignments import ManageAssignments
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.assignments import SqlAlchemyAssignmentRepository
    from azs.infrastructure.models import AuditEvent, CrewMember
    from azs.presentation.access import principal_dependency
    from azs.presentation.assignments import assignment_router

    issuer = "https://local.test/realms/test"
    tag = uuid4().hex

    class Verifier:
        def verify(self, token: str):
            return VerifiedIdentity(issuer, f"{tag}-{token}", "2")

    with Session(engine) as session:
        manager = User(identity_subject=f"{tag}-manager", display_name="Test manager",
                       role_code="manager", status="approved")
        specialist = User(identity_subject=f"{tag}-specialist", display_name="Test specialist",
                          role_code="specialist", status="approved")
        new_specialist = User(identity_subject=f"{tag}-new", display_name="Test new",
                              role_code="specialist", status="approved")
        region = Region(code=tag, name="Synthetic")
        m1 = Management(code=f"{tag}-1", name="Synthetic 1")
        m2 = Management(code=f"{tag}-2", name="Synthetic 2")
        session.add_all([region, m1, m2, manager, specialist, new_specialist])
        session.flush()
        departments = [Department(management_id=m.id, code=tag, name="Synthetic")
                       for m in (m1, m2)]
        session.add_all(departments)
        session.flush()
        crews = [Crew(department_id=d.id, code=str(i), name="Synthetic")
                 for i, d in enumerate([departments[0], departments[0], departments[1]])]
        session.add_all(crews)
        session.flush()
        station = Station(number=tag, name="Synthetic", address="Synthetic", region_id=region.id)
        session.add_all([
            station, UserScope(user_id=manager.id, management_id=m1.id),
            CrewMember(user_id=specialist.id, crew_id=crews[0].id),
            CrewMember(user_id=new_specialist.id, crew_id=crews[1].id),
        ])
        session.flush()
        assignment = StationAssignment(
            station_id=station.id, crew_id=crews[0].id, specialist_id=specialist.id,
            starts_at=datetime.now(UTC) - timedelta(days=1),
        )
        session.add(assignment)
        session.flush()
        station_id, previous_id, manager_id = station.id, assignment.id, manager.id
        target_id, foreign_id, target_user_id = crews[1].id, crews[2].id, new_specialist.id
        specialist_id = specialist.id
        session.commit()

    app = FastAPI()
    auth = Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    app.include_router(assignment_router(
        ManageAssignments(SqlAlchemyAssignmentRepository(engine)), principal_dependency(auth)
    ))
    path = f"/api/v1/stations/{station_id}/assignment"
    command = {"expected_assignment_id": str(previous_id), "crew_id": str(target_id),
               "specialist_id": str(target_user_id)}
    headers = {"Authorization": "Bearer manager"}
    with TestClient(app) as client:
        assert client.get(path, headers=headers).json()["id"] == str(previous_id)
        assert client.get(path, headers={"Authorization": "Bearer specialist"}).status_code == 403
        assert client.post(path, headers=headers, json=command | {
            "crew_id": str(foreign_id)
        }).status_code == 404
        assert client.post(path, headers=headers, json=command | {
            "specialist_id": str(specialist_id)
        }).status_code == 404
        with Session(engine) as session:
            maintenance = Maintenance(station_id=station_id, period_month=date(2027, 1, 1))
            session.add(maintenance)
            session.commit()
            maintenance_id = maintenance.id
        assert client.post(path, headers=headers, json=command).status_code == 409
        with Session(engine) as session:
            session.delete(session.get(Maintenance, maintenance_id))
            session.commit()
        result = client.post(path, headers=headers, json=command)
        assert result.status_code == 200
        new_id = result.json()["id"]
        assert result.json()["crew_id"] == str(target_id)
        assert client.post(path, headers=headers, json=command).status_code == 409
        history = client.get(path + "/history", headers=headers).json()
        assert [x["id"] for x in history] == [new_id, str(previous_id)]
        assert history[0]["ends_at"] is None
        assert history[1]["ends_at"] == history[0]["starts_at"]
    with Session(engine) as session:
        event = session.scalar(select(AuditEvent).where(AuditEvent.entity_id == station_id))
        assert event.actor_id == manager_id and event.action == "assignment.transfer"
        assert event.old_values["assignment_id"] == str(previous_id)
        assert event.new_values["assignment_id"] == new_id


def test_administration_permissions_and_reference_versions(engine):
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.administration import Administration
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.administration import SqlAlchemyAdministrationRepository
    from azs.infrastructure.models import AuditEvent
    from azs.presentation.access import principal_dependency
    from azs.presentation.administration import administration_router

    tag = uuid4().hex
    issuer = "https://local.test/realms/test"

    class Verifier:
        def verify(self, token: str):
            return VerifiedIdentity(issuer, f"{tag}-{token}", "2")

    with Session(engine) as session:
        admin = User(identity_subject=f"{tag}-admin", display_name="Test admin",
                     role_code="admin", status="approved")
        specialist = User(identity_subject=f"{tag}-specialist", display_name="Test specialist",
                          role_code="specialist", status="approved")
        session.add_all([admin, specialist])
        session.flush()
        user_id, admin_id = specialist.id, admin.id
        version = specialist.version
        session.commit()

    app = FastAPI()
    auth = Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    app.include_router(administration_router(
        Administration(SqlAlchemyAdministrationRepository(engine)), principal_dependency(auth)
    ))
    admin_headers = {"Authorization": "Bearer admin"}
    specialist_headers = {"Authorization": "Bearer specialist"}
    with TestClient(app) as client:
        assert client.get("/api/v1/admin/users", headers=specialist_headers).status_code == 403
        assert client.get("/api/v1/admin/users", headers=admin_headers).status_code == 200
        command = {"role": "specialist", "status": "disabled", "expected_version": version}
        assert client.patch(f"/api/v1/admin/users/{admin_id}", headers=admin_headers,
                            json=command).status_code == 409
        response = client.patch(f"/api/v1/admin/users/{user_id}", headers=admin_headers, json=command)
        assert response.status_code == 200 and response.json()["status"] == "disabled"
        assert client.get("/api/v1/references", headers=specialist_headers).status_code == 401
        assert client.patch(f"/api/v1/admin/users/{user_id}", headers=admin_headers,
                            json=command).status_code == 409
        new = client.post("/api/v1/admin/references", headers=admin_headers,
                          json={"kind": "test", "code": tag, "name": "First"})
        assert new.status_code == 200
        old_id = new.json()["id"]
        assert client.post("/api/v1/admin/references", headers=admin_headers,
                           json={"kind": "test", "code": tag, "name": "Duplicate"}).status_code == 409
        revised = client.post(f"/api/v1/admin/references/{old_id}/revision", headers=admin_headers,
                              json={"name": "Second", "expected_version": new.json()["version"]})
        assert revised.status_code == 200 and revised.json()["revision"] == 2
        new_id = revised.json()["id"]
        assert old_id != new_id
        result = client.get("/api/v1/references?kind=test", headers=admin_headers).json()
        assert any(x["id"] == new_id for x in result["items"])
        assert all(x["id"] != old_id for x in result["items"])
        assert client.post(f"/api/v1/admin/references/{new_id}/archive", headers=admin_headers,
                           json={"expected_version": revised.json()["version"]}).status_code == 200
    with Session(engine) as session:
        rows = list(session.scalars(select(ReferenceValue).where(ReferenceValue.code == tag)))
        assert sorted((row.revision, row.name, row.active) for row in rows) == [
            (1, "First", False), (2, "Second", False)
        ]
        audit = list(session.scalars(select(AuditEvent).where(AuditEvent.actor_id == admin_id)))
        assert {event.action for event in audit} == {
            "user.update_access", "reference.create", "reference.revise", "reference.archive"
        }


def test_station_catalog_integrity_and_scope(engine):
    from datetime import timedelta

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.administration import Administration
    from azs.application.organization import ReadOrganization
    from azs.application.requests import ManageRequests
    from azs.application.stations import ManageStations
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.administration import SqlAlchemyAdministrationRepository
    from azs.infrastructure.models import (
        AuditEvent,
        CrewMember,
        Notification,
        Request,
        RequestCommand,
        RequestStatusHistory,
    )
    from azs.infrastructure.organization import SqlAlchemyOrganizationRepository
    from azs.infrastructure.requests import SqlAlchemyRequestRepository
    from azs.infrastructure.stations import SqlAlchemyStationRepository
    from azs.presentation.access import principal_dependency
    from azs.presentation.administration import administration_router
    from azs.presentation.organization import organization_router
    from azs.presentation.requests import request_router
    from azs.presentation.stations import station_router

    tag = uuid4().hex
    issuer = "https://local.test/realms/test"

    class Verifier:
        def verify(self, token: str):
            return VerifiedIdentity(issuer, f"{tag}-{token}", "2")

    with Session(engine) as session:
        manager = User(identity_subject=f"{tag}-manager", display_name="Test manager",
                       role_code="manager", status="approved")
        specialist = User(identity_subject=f"{tag}-specialist", display_name="Test specialist",
                          role_code="specialist", status="approved")
        other = User(identity_subject=f"{tag}-other", display_name="Other manager",
                     role_code="manager", status="approved")
        region = Region(code=tag, name="Synthetic region")
        management = Management(code=tag, name="Synthetic management")
        category = ReferenceValue(kind="request_category", code=tag, name="Synthetic category")
        admin = User(identity_subject=f"{tag}-admin", display_name="Test admin",
                     role_code="admin", status="approved")
        session.add_all([manager, specialist, other, region, management, category, admin])
        session.flush()
        department = Department(management_id=management.id, code=tag, name="Synthetic department")
        session.add(department)
        session.flush()
        crew = Crew(department_id=department.id, code=tag, name="Synthetic crew")
        session.add(crew)
        session.flush()
        session.add_all([
            UserScope(user_id=manager.id, management_id=management.id),
            CrewMember(user_id=specialist.id, crew_id=crew.id),
        ])
        manager_id, crew_id, specialist_id, region_id = manager.id, crew.id, specialist.id, region.id
        category_id = category.id
        session.commit()

    app = FastAPI()
    auth = principal_dependency(Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer)))
    app.include_router(organization_router(ReadOrganization(SqlAlchemyOrganizationRepository(engine)), auth))
    app.include_router(station_router(ManageStations(SqlAlchemyStationRepository(engine)), auth))
    app.include_router(request_router(ManageRequests(SqlAlchemyRequestRepository(engine)), auth))
    app.include_router(administration_router(Administration(SqlAlchemyAdministrationRepository(engine)), auth))
    admin_headers = {"Authorization": "Bearer admin"}
    manager_headers = {"Authorization": "Bearer manager"}
    specialist_headers = {"Authorization": "Bearer specialist"}
    other_headers = {"Authorization": "Bearer other"}
    payload = {
        "number": tag, "name": "Synthetic station", "address": f"Synthetic {tag}",
        "latitude": 12.345, "longitude": -156.78, "region_id": str(region_id),
        "manager_contact": None, "input_method": "coordinates",
        "crew_id": str(crew_id), "specialist_id": str(specialist_id),
    }
    with TestClient(app) as client:
        assert client.post("/api/v1/stations", headers=specialist_headers, json=payload).status_code == 403
        assert client.post("/api/v1/stations", headers=other_headers, json=payload).status_code == 404
        assert client.post("/api/v1/stations", headers=manager_headers,
                           json=payload | {"latitude": 91}).status_code == 422
        result = client.post("/api/v1/stations", headers=manager_headers, json=payload)
        assert result.status_code == 201, result.text
        card = result.json()
        station_id = card["id"]
        assert card["crew_id"] == str(crew_id) and card["specialist_id"] == str(specialist_id)
        assert client.get(f"/api/v1/stations/{station_id}/card", headers=other_headers).status_code == 404
        assert client.get(f"/api/v1/stations/{station_id}/card", headers=specialist_headers).json() == card
        assert client.get(f"/api/v1/stations?crew_id={crew_id}", headers=manager_headers).json()["total"] == 1
        page = client.get(f"/api/v1/stations?region_id={region_id}", headers=specialist_headers).json()
        assert page["total"] == 1 and page["items"][0]["latitude"] == payload["latitude"]
        assert page["items"][0]["longitude"] == payload["longitude"]
        assert client.get(f"/api/v1/stations?region_id={uuid4()}",
                          headers=specialist_headers).json()["total"] == 0
        assert client.get(f"/api/v1/stations?region_id={region_id}",
                          headers=other_headers).json()["total"] == 0
        for changes in [
            {"number": tag.upper(), "address": "Distinct", "latitude": 33},
            {"number": f"{tag}-2", "address": payload["address"].upper(), "latitude": 33},
            {"number": f"{tag}-3", "address": "Distinct", "latitude": 12.34501},
        ]:
            assert client.post("/api/v1/stations", headers=manager_headers,
                               json=payload | changes).status_code == 409
        create = {"command_id": str(uuid4()), "category_id": str(category_id), "description": "Synthetic work"}
        work_path = f"/api/v1/stations/{station_id}/requests"
        path = f"/api/v1/admin/references/{category_id}/contracts"
        today = datetime.now(UTC).date()
        start = str(today)
        terms = {"contract_version": "v1", "effective_from": start, "duration_minutes": 120,
                 "critical": True, "calendar": "continuous", "start": "created_at"}
        assert client.get(path, headers=manager_headers).status_code == 403
        assert client.post(path, headers=specialist_headers, json=terms).status_code == 403
        for invalid in [{"calendar":"unsupported"}, {"duration_minutes":0}, {"start":"unknown"}]:
            assert client.post(path, headers=admin_headers, json=terms | invalid).status_code == 422
        rule = client.post(path, headers=admin_headers, json=terms)
        assert rule.status_code == 201, rule.text
        assert client.post(path, headers=admin_headers, json=terms).status_code == 409
        created = client.post(work_path, headers=manager_headers, json=create)
        assert created.status_code == 201, created.text
        work = created.json()
        assert work["contract_rule_id"] == rule.json()["id"]
        assert work["critical"] and not work["overdue"]
        assert datetime.fromisoformat(work["due_at"]) - datetime.fromisoformat(
            work["created_at"]) == timedelta(minutes=120)
        tomorrow = str(today + timedelta(days=1))
        next_terms = terms | {"contract_version":"v2", "effective_from":tomorrow,
                               "critical":False, "duration_minutes":30}
        assert client.post(path, headers=admin_headers, json=next_terms).status_code == 201
        entries = client.get(path, headers=admin_headers).json()["items"]
        assert len(entries) == 2 and entries[1]["effective_to"] == tomorrow
        assert client.get(work_path, headers=manager_headers).json()["items"][0] == work
        assert work["status"] == "new" and work["assignee_id"] == str(specialist_id)
        assert client.post(work_path, headers=manager_headers, json=create).json()["id"] == work["id"]
        assert client.post(work_path, headers=manager_headers,
                           json=create | {"description": "Different"}).status_code == 409
        assert client.get(work_path, headers=other_headers).status_code == 404
        assert client.get(work_path, headers=specialist_headers).json()["total"] == 1
        command_path = f"/api/v1/requests/{work['id']}/commands"
        invalid = {"command_id": str(uuid4()), "expected_version": work["version"], "action": "accept"}
        assert client.post(command_path, headers=manager_headers, json=invalid).status_code == 409
        for role, action, status, comment in [
            (specialist_headers, "start", "in_progress", None),
            (specialist_headers, "submit", "review", "Synthetic result"),
            (manager_headers, "return", "returned", "Clarify result"),
            (specialist_headers, "start", "in_progress", None),
            (specialist_headers, "submit", "review", "Corrected result"),
            (manager_headers, "accept", "closed", None),
        ]:
            command = {"command_id": str(uuid4()), "expected_version": work["version"],
                       "action": action, "text": comment}
            response = client.post(command_path, headers=role, json=command)
            assert response.status_code == 200, response.text
            work = response.json()
            assert work["status"] == status
            assert client.post(command_path, headers=role, json=command).json()["version"] == work["version"]
        detail = client.get(f"/api/v1/requests/{work['id']}", headers=manager_headers).json()
        assert len(detail["history"]) == 7
        assert detail["comments"][0]["body"] == "Clarify result"
        assert detail["request"]["result"] == "Corrected result"
        with Session(engine) as session:
            assignment = session.scalar(select(StationAssignment).where(
                StationAssignment.station_id == UUID(station_id)
            ))
            assignment.specialist_id = None
            session.commit()
        exception = client.post(work_path, headers=manager_headers, json=create | {
            "command_id": str(uuid4()), "description": "Unassigned synthetic request",
        })
        assert exception.status_code == 201 and exception.json()["status"] == "assignment_exception"
        assert exception.json()["assignee_id"] is None
        exception_id = UUID(exception.json()["id"])
        with Session(engine) as session:
            notice = session.scalar(select(Notification).where(Notification.request_id == exception_id))
            assert notice.recipient_id == manager_id and notice.event_type == "request.assignment_exception"
            # Cleanup only the synthetic exception fixture: downgrade intentionally refuses loss of
            # assignment-exception history on any database containing such records.
            session.delete(notice)
            session.flush()
            for model in [RequestCommand, RequestStatusHistory]:
                for item in session.scalars(select(model).where(model.request_id == exception_id)):
                    session.delete(item)
            session.flush()
            session.delete(session.get(Request, exception_id))
            assignment = session.scalar(select(StationAssignment).where(
                StationAssignment.station_id == UUID(station_id)
            ))
            assignment.specialist_id = specialist_id
            session.commit()
        edit = payload | {"expected_version": card["version"], "name": "Updated"}
        change = client.patch(f"/api/v1/stations/{station_id}", headers=manager_headers, json=edit)
        assert change.status_code == 200 and change.json()["version"] > card["version"]
        assert (
            client.patch(
                f"/api/v1/stations/{station_id}", headers=manager_headers, json=edit
            ).status_code
            == 409
        )
        new_version = change.json()["version"]
        with Session(engine) as session:
            session.add(Maintenance(station_id=UUID(station_id), period_month=date(2027, 1, 1)))
            session.commit()
        assert (
            client.post(
                f"/api/v1/stations/{station_id}/archive",
                headers=manager_headers,
                json={"expected_version": new_version},
            ).status_code
            == 409
        )
        with Session(engine) as session:
            maintenance = session.scalar(
                select(Maintenance).where(Maintenance.station_id == UUID(station_id))
            )
            session.delete(maintenance)
            session.commit()
        assert (
            client.post(
                f"/api/v1/stations/{station_id}/archive",
                headers=manager_headers,
                json={"expected_version": new_version},
            ).status_code
            == 204
        )
        assert (
            client.get(f"/api/v1/stations/{station_id}/card", headers=manager_headers).status_code
            == 404
        )
        assert client.get("/api/v1/stations", headers=specialist_headers).json()["total"] == 0
    with Session(engine) as session:
        audit = list(session.scalars(select(AuditEvent).where(AuditEvent.actor_id == manager_id)))
        assert {event.action for event in audit if event.entity_type == "station"} == {
            "station.create",
            "station.update",
            "station.archive",
        }
        assert (
            next(event for event in audit if event.action == "station.create").new_values[
                "input_method"
            ]
            == "coordinates"
        )
        archived = session.get(Station, UUID(station_id))
        assert not archived.active


def test_monthly_service_and_markers(engine):
    from concurrent.futures import ThreadPoolExecutor
    from datetime import timedelta
    from zoneinfo import ZoneInfo

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.maintenance import ManageMaintenance
    from azs.application.organization import ReadOrganization
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.maintenance import SqlAlchemyMaintenanceRepository
    from azs.infrastructure.models import AuditEvent, CrewMember, Request
    from azs.infrastructure.organization import SqlAlchemyOrganizationRepository
    from azs.presentation.access import principal_dependency
    from azs.presentation.maintenance import maintenance_router
    from azs.presentation.organization import organization_router

    tag = uuid4().hex
    issuer = "https://local.test/realms/test"

    class Verifier:
        def verify(self, token: str):
            return VerifiedIdentity(issuer, f"{tag}-{token}", "2")

    with Session(engine) as session, session.begin():
        users = {
            name: User(
                identity_subject=f"{tag}-{name}",
                display_name=name,
                role_code=role,
                status="approved",
            )
            for name, role in (
                ("tech", "specialist"),
                ("other", "specialist"),
                ("manager", "manager"),
                ("outside", "manager"),
                ("admin", "admin"),
            )
        }
        region = Region(code=tag, name="Test")
        org = Management(code=tag, name="Test")
        category = ReferenceValue(kind="request_category", code=tag, name="Test")
        session.add_all([region, org, category, *users.values()])
        session.flush()
        dept = Department(management_id=org.id, code=tag, name="Test")
        session.add(dept)
        session.flush()
        crew = Crew(department_id=dept.id, code=tag, name="Test")
        station = Station(number=tag, name="Test", address="Test", region_id=region.id)
        session.add_all([crew, station])
        session.flush()
        tech, manager = users["tech"].id, users["manager"].id
        station_id, crew_id, category_id = station.id, crew.id, category.id
        member = CrewMember(user_id=tech, crew_id=crew.id)
        assignment = StationAssignment(
            station_id=station_id,
            crew_id=crew.id,
            specialist_id=tech,
            starts_at=datetime.now(UTC) - timedelta(days=70),
        )
        session.add_all([member, assignment, UserScope(user_id=manager, department_id=dept.id)])
        session.flush()
        member_id, assignment_id = member.id, assignment.id

    service = SqlAlchemyMaintenanceRepository(engine, ZoneInfo("UTC"))
    now = datetime.now(UTC)
    month = now.date().replace(day=1)
    previous = (month - timedelta(days=1)).replace(day=1)
    service.rollover(now.replace(day=1) - timedelta(days=33))
    assert service.rollover()[0] >= 1
    assert service.rollover() == (0, 0)
    app = FastAPI()
    auth = principal_dependency(
        Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    )
    app.include_router(maintenance_router(ManageMaintenance(service), auth))
    app.include_router(
        organization_router(ReadOrganization(SqlAlchemyOrganizationRepository(engine)), auth)
    )

    def headers(role):
        return {"Authorization": f"Bearer {role}"}

    journal = "/api/v1/maintenance"
    detail = f"/api/v1/stations/{station_id}"
    with TestClient(app) as client:

        def color():
            return client.get(detail, headers=headers("manager")).json()["marker_color"]

        assert client.get("/api/v1/overview", headers=headers("tech")).status_code == 403
        assert (
            client.get("/api/v1/stations?attention=late", headers=headers("tech")).status_code
            == 403
        )
        assert client.get("/api/v1/overview", headers=headers("outside")).json()["pending"] == 0
        assert client.get("/api/v1/overview", headers=headers("manager")).json()["pending"] == 1
        assert color() == "yellow"
        assert client.get(journal).status_code == 401
        assert client.get(journal, headers=headers("admin")).status_code == 403
        assert (
            client.get(
                journal, headers=headers("manager"), params={"month": "2026-03-19"}
            ).status_code
            == 422
        )
        for role in ["other", "outside"]:
            assert client.get(journal, headers=headers(role)).json()["total"] == 0
        assert (
            client.get(journal, headers=headers("manager"), params={"crew_id": uuid4()}).json()[
                "total"
            ]
            == 0
        )
        page = client.get(journal, headers=headers("tech"), params={"limit": 1}).json()
        assert page["current_month"] == str(month)
        assert page["total"] == 2 and len(page["items"]) == 1
        item = page["items"][0]
        assert item["can_complete"] and item["assignee_id"] == str(tech)
        assert item["status"] == "pending" and item["period_month"] == str(month)
        filters = {
            "station_id": station_id,
            "crew_id": crew_id,
            "status": "overdue",
            "assignee_id": tech,
        }
        overdue = client.get(journal, headers=headers("manager"), params=filters).json()
        assert overdue["total"] == 1 and not overdue["items"][0]["can_complete"]
        assert (
            client.post(
                journal + "/" + overdue["items"][0]["id"] + "/complete",
                headers=headers("tech"),
                json={"version": 2},
            ).status_code
            == 409
        )
        path = f"{journal}/{item['id']}/complete"

        def complete(role, **body):
            return client.post(path, headers=headers(role), json={"version": 1} | body)

        assert complete("manager").status_code == 403
        assert complete("other").status_code == 404
        assert complete("tech", version=99).status_code == 409
        assert complete("tech", completed_by=str(manager)).status_code == 422
        with ThreadPoolExecutor(max_workers=2) as pool:
            a, b = list(pool.map(complete, ["tech", "tech"]))
        assert a.status_code == b.status_code == 200 and a.json() == b.json()
        assert a.json()["completed_by"] == str(tech) and a.json()["status"] == "completed"
        assert color() == "green"
        with Session(engine) as session, session.begin():
            events = list(
                session.scalars(
                    select(AuditEvent).where(
                        AuditEvent.entity_id == UUID(item["id"]),
                        AuditEvent.action == "maintenance.complete",
                    )
                )
            )
            assert len(events) == 1 and events[0].actor_id == tech
            request = Request(
                station_id=station_id, category_id=category_id, critical=True, description="Test"
            )
            session.add(request)
            session.flush()
            request_id = request.id
        assert color() == "red"
        with Session(engine) as session, session.begin():
            work = session.get(Request, request_id)
            work.critical = False
            work.due_at = now - timedelta(minutes=1)
        assert color() == "red"
        counts = client.get("/api/v1/overview", headers=headers("manager")).json()
        assert counts == {
            "open": 1,
            "late": 1,
            "critical": 0,
            "completed": 1,
            "pending": 0,
            "missed": 0,
        }
        for key, count in counts.items():
            items = client.get(
                "/api/v1/stations", headers=headers("manager"), params={"attention": key}
            )
            assert items.json()["total"] == count
        with Session(engine) as session, session.begin():
            work = session.get(Request, request_id)
            work.closed_at, work.status = now, "closed"
        assert color() == "green"
        with Session(engine) as session, session.begin():
            session.add(
                Maintenance(
                    station_id=station_id,
                    period_month=previous,
                    assignment_id=assignment_id,
                    assignee_id=tech,
                )
            )
            session.get(CrewMember, member_id).active = False
        assert color() == "red"
        assert complete("tech").status_code == 404
        assert client.get(journal, headers=headers("tech")).json()["total"] == 0
        assert service.rollover()[1] == 1
        assert client.get(journal, headers=headers("manager"), params=filters).json()["total"] == 2


def test_local_demo_requires_approved_roles_and_is_not_reapplied(engine):
    from azs.demo import CODE, populate

    manager, tech = uuid4(), uuid4()
    with Session(engine) as session, session.begin():
        for identity, role in [(manager, "manager"), (tech, "specialist")]:
            session.add(
                User(
                    identity_subject=str(identity),
                    role_code=role,
                    display_name="Test",
                    status="approved",
                )
            )
    with pytest.raises(ValueError):
        populate(engine, tech, manager)
    populate(engine, manager, tech)
    with pytest.raises(ValueError):
        populate(engine, manager, tech)
    with Session(engine) as session:
        station = session.scalars(select(Station).where(Station.number == CODE)).one()
        assigned = session.scalar(
            select(StationAssignment).where(StationAssignment.station_id == station.id)
        )
        assert session.get(User, assigned.specialist_id).identity_subject == str(tech)


def test_equipment_register_scope_versions_and_history(engine, monkeypatch):
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs import demo
    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.equipment import RegisterEquipment
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.equipment import SqlEquipmentRepository
    from azs.infrastructure.models import AuditEvent, CrewMember, Request
    from azs.presentation.access import principal_dependency
    from azs.presentation.equipment import equipment_router

    issuer = "https://id.test"
    roles = {"head": "manager", "tech": "specialist", "other": "specialist", "admin": "admin"}
    subjects = {key: uuid4() for key in roles}

    class Verifier:
        def verify(self, token):
            return VerifiedIdentity(issuer, str(subjects[token]), "2")

    def headers(token):
        return {"Authorization": f"Bearer {token}"}

    monkeypatch.setattr(demo, "CODE", uuid4().hex)
    with Session(engine) as db, db.begin():
        for key, role in roles.items():
            db.add(
                User(
                    identity_subject=str(subjects[key]),
                    role_code=role,
                    display_name=key,
                    status="approved",
                )
            )
    demo.populate(engine, subjects["head"], subjects["tech"])
    with Session(engine) as db, db.begin():
        station = db.scalar(select(Station).where(Station.number == demo.CODE))
        assignment = db.scalar(
            select(StationAssignment).where(StationAssignment.station_id == station.id)
        )
        tech = assignment.specialist_id
        categories = dict(
            db.execute(
                select(ReferenceValue.kind, ReferenceValue.id).where(
                    ReferenceValue.code == demo.CODE
                )
            ).all()
        )
        foreign = Station(
            number=uuid4().hex, name="Другая", address="Тест", region_id=station.region_id
        )
        db.add(foreign)
        db.flush()
        different = StationAssignment(
            station_id=foreign.id,
            crew_id=assignment.crew_id,
            specialist_id=tech,
            starts_at=datetime.now(UTC),
        )
        db.add(different)
        db.flush()

        def linked(work):
            values = {"station_id": work.station_id, "assignment_id": work.id, "assignee_id": tech}
            request = Request(
                **values, category_id=categories["request_category"], description="Test"
            )
            cycle = Maintenance(
                **values,
                period_month=date(2030, 1, 1),
                status="completed",
                completed_at=datetime.now(UTC),
                completed_by=tech,
            )
            db.add_all([request, cycle])
            db.flush()
            return {"request_id": str(request.id), "maintenance_id": str(cycle.id)}

        links, wrong = linked(assignment), linked(different)
        pending = Maintenance(
            station_id=station.id,
            period_month=date(2030, 2, 1),
            assignment_id=assignment.id,
            assignee_id=tech,
        )
        db.add(pending)
        db.flush()
        pending_id = str(pending.id)
        path = f"/api/v1/stations/{station.id}/equipment"
        other_path = f"/api/v1/stations/{foreign.id}/equipment"

    app = FastAPI()
    auth = Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    app.include_router(
        equipment_router(
            RegisterEquipment(SqlEquipmentRepository(engine)), principal_dependency(auth)
        )
    )
    fields = {"category_id": str(categories["equipment"]), "model": "Test", "quantity": 1}
    item = str(uuid4())
    create = dict(fields, id=item)
    edit = dict(fields, quantity=2, serial_number="N-123", expected_version=1)
    actor, head = headers("tech"), headers("head")
    with TestClient(app) as client:
        assert client.get(path).status_code == 401
        assert client.get(path, headers=headers("admin")).status_code == 403
        assert client.get(path, headers=headers("other")).status_code == 404
        assert client.post(path, headers=head, json=create).status_code == 403
        for invalid in [{"quantity": 0}, {"role": "manager"}, {"model": "  "}, {"quantity": True}]:
            assert client.post(path, headers=actor, json=create | invalid).status_code == 422
        invalid = dict(create, category_id=str(categories["request_category"]))
        assert client.post(path, headers=actor, json=invalid).status_code == 409
        saved = client.post(path, headers=actor, json=create)
        assert saved.status_code == 201
        assert saved.json()["serial_number"] is None and saved.json()["version"] == 1
        assert client.post(path, headers=actor, json=create).json() == saved.json()
        assert client.post(path, headers=actor, json=dict(create, model="Y")).status_code == 409
        assert client.get(path, headers=head).json() == {"items": [saved.json()], "total": 1}
        assert client.get(path + "?offset=1", headers=head).json() == {"items": [], "total": 1}

        card = f"{path}/{item}"
        assert client.patch(f"{other_path}/{item}", headers=actor, json=edit).status_code == 404
        revised = client.patch(card, headers=actor, json=edit).json()
        assert revised["version"] == 2 and revised["updated_by"] == str(tech)
        assert client.patch(card, headers=actor, json=edit).json() == revised
        assert client.patch(card, headers=actor, json=dict(edit, quantity=3)).status_code == 409
        events = card + "/events"
        event = {"id": str(uuid4()), "event_type": "fault", "note": "Сбой"}
        for link in [{"maintenance_id": pending_id}, *[{k: v} for k, v in wrong.items()]]:
            assert client.post(events, headers=actor, json=event | link).status_code == 404
        for kind in ("maintenance", "fault", "replacement"):
            payload = dict(event, id=str(uuid4()), event_type=kind, **links)
            entry = client.post(events, headers=actor, json=payload)
            assert entry.status_code == 201
            assert client.post(events, headers=actor, json=payload).json() == entry.json()
            assert (
                client.post(events, headers=actor, json=dict(payload, note="X")).status_code == 409
            )
        history = client.get(path + "/history", headers=head).json()
        assert history["total"] == 5
        assert client.get(f"{path}/history?equipment_id={item}", headers=actor).json() == history
        assert (
            client.get(f"{other_path}/history?equipment_id={item}", headers=actor).status_code
            == 404
        )
        rows = history["items"]
        assert all(r["actor_name"] == "tech" and r["occurred_at"] for r in rows)
        assert rows[0]["request_id"] == links["request_id"]
        assert rows[0]["maintenance_id"] == links["maintenance_id"]
        assert rows[-2]["details"]["before"]["quantity"] == 1
        assert rows[-2]["details"]["after"]["quantity"] == 2
        with Session(engine) as db, db.begin():
            assert (
                len(db.scalars(select(AuditEvent).where(AuditEvent.entity_id == UUID(item))).all())
                == 5
            )
            db.scalar(select(CrewMember).where(CrewMember.user_id == tech)).active = False
        assert client.get(path + "/history", headers=actor).status_code == 404
        assert client.post(events, headers=actor, json=payload).status_code == 404


def test_manager_reports_respect_scope_filters_and_local_month(engine, monkeypatch):
    from zoneinfo import ZoneInfo

    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from azs import demo
    from azs.application.access import Authenticate, VerifiedIdentity
    from azs.application.reports import ReadReports
    from azs.infrastructure.access import SqlAlchemyPrincipalRepository
    from azs.infrastructure.models import Request
    from azs.infrastructure.reports import SqlReportRepository
    from azs.presentation.access import principal_dependency
    from azs.presentation.reports import report_router

    issuer = "https://id.test"
    identities = {name: uuid4() for name in ("manager", "specialist", "admin", "outside", "second")}
    with Session(engine) as db, db.begin():
        for key, subject in identities.items():
            db.add(
                User(
                    identity_subject=str(subject),
                    role_code={"outside": "manager", "second": "specialist"}.get(key, key),
                    display_name=key,
                    status="approved",
                )
            )

    def seed(manager, specialist):
        code = uuid4().hex
        monkeypatch.setattr(demo, "CODE", code)
        demo.populate(engine, identities[manager], identities[specialist])
        with Session(engine) as db, db.begin():
            station = db.scalar(select(Station).where(Station.number == code))
            assignment = db.scalar(
                select(StationAssignment).where(StationAssignment.station_id == station.id)
            )
            categories = dict(
                db.execute(
                    select(ReferenceValue.kind, ReferenceValue.id).where(
                        ReferenceValue.code == code
                    )
                ).all()
            )
            pump = Equipment(
                station_id=station.id,
                category_id=categories["equipment"],
                model="Model",
                quantity=2,
            )
            db.add(pump)
            for hour in (20, 21):
                row = Request(
                    station_id=station.id,
                    assignment_id=assignment.id,
                    assignee_id=assignment.specialist_id,
                    description=str(hour),
                    category_id=categories["request_category"],
                    created_at=datetime(2030, 1, 31, hour, 0, tzinfo=UTC),
                )
                db.add(row)
            db.flush()
            return (
                {
                    "region_id": str(station.region_id),
                    "crew_id": str(assignment.crew_id),
                    "assignee_id": str(assignment.specialist_id),
                },
                str(pump.id),
                str(row.id),
            )

    own, equipment_id, request_id = seed("manager", "specialist")
    outside, _, _ = seed("outside", "second")

    class Verifier:
        def verify(self, token):
            return VerifiedIdentity(issuer, str(identities[token]), "2")

    app = FastAPI()
    auth = Authenticate(Verifier(), SqlAlchemyPrincipalRepository(engine, issuer))
    app.include_router(
        report_router(
            ReadReports(SqlReportRepository(engine, ZoneInfo("Europe/Moscow"))),
            principal_dependency(auth),
        )
    )
    with TestClient(app) as client:

        def get(kind="requests", token="manager", **params):
            return client.get(
                f"/api/v1/reports/{kind}",
                headers={"Authorization": f"Bearer {token}"},
                params=params,
            )

        for kind in ("equipment", "requests"):
            assert client.get(f"/api/v1/reports/{kind}").status_code == 401
            for role in ("admin", "specialist"):
                assert get(kind, role).status_code == 403
            assert get(kind, role="admin").status_code == 422
            for key in ("region_id", "crew_id"):
                assert get(kind, **{key: outside[key]}).json()["total"] == 0
            assert get(kind, department_id=str(uuid4())).json()["total"] == 0
            assert get(kind, month="2030-01-02").status_code == 422
            assert get(kind, limit=51).status_code == 422
        assert get("equipment", status="new").status_code == 422
        page = get("equipment").json()
        assert page["total"] == 1 and page["items"][0]["id"] == equipment_id
        assert page["items"][0]["quantity"] == 2
        assert get(assignee_id=outside["assignee_id"]).json()["total"] == 0
        assert get(status="closed").json()["total"] == 0
        assert get(limit=1, offset=1).json()["items"][0]["description"] == "20"
        page = get(**own, status="new", month="2030-02-01").json()
        assert page["total"] == 1 and page["items"][0]["id"] == request_id
        assert page["items"][0]["assignee_name"] == "specialist"
        assert page["checked_at"] and page["timezone"] == "Europe/Moscow"
        assert get().json()["total"] == 2
        with Session(engine) as db, db.begin():
            user = db.scalar(
                select(User).where(User.identity_subject == str(identities["manager"]))
            )
            db.delete(db.scalar(select(UserScope).where(UserScope.user_id == user.id)))
        assert get().json()["total"] == get("equipment").json()["total"] == 0


def test_restore_on_separate_local_cluster(engine, monkeypatch, tmp_path):
    """Opt in with a clean azs_ci_restore_test database on a second PostgreSQL port."""
    from sqlalchemy.engine import make_url

    from azs import backup, demo

    port = os.getenv("AZS_RESTORE_TEST_PORT")
    if not port:
        pytest.skip("Set AZS_RESTORE_TEST_PORT to run a restore drill on a second cluster")
    source = make_url(os.environ["AZS_TEST_DATABASE_URL"])
    if source.host != "127.0.0.1" or not port.isdecimal() or int(port) == (source.port or 5432):
        pytest.fail("Two isolated loopback clusters on different ports required")
    manager, tech = uuid4(), uuid4()
    monkeypatch.setattr(demo, "CODE", uuid4().hex)
    with Session(engine) as db, db.begin():
        for key, role in [(manager, "manager"), (tech, "specialist")]:
            db.add(
                User(
                    identity_subject=str(key),
                    role_code=role,
                    status="approved",
                    display_name="Drill",
                )
            )
    demo.populate(engine, manager, tech)
    monkeypatch.setenv("PGHOST", "127.0.0.1")
    monkeypatch.setenv("PGUSER", source.username)
    monkeypatch.setenv("PGPORT", str(source.port or 5432))
    monkeypatch.setenv("PGDATABASE", source.database)
    if source.password:
        monkeypatch.setenv("PGPASSWORD", source.password)
    folder = tmp_path / "recovery"
    expected = backup.create(folder)
    assert expected["state"]["tables"]["station_assignments"]["rows"] > 0
    monkeypatch.setenv("PGDATABASE", "azs_ci_restore_test")
    monkeypatch.setenv("PGPORT", port)
    assert backup.restore_test(folder) == expected
    with pytest.raises(backup.BackupError, match="empty"):
        backup.restore_test(folder)
