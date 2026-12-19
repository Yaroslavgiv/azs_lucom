from uuid import UUID

from sqlalchemy import func, or_, select
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.assignments import (
    Assignment,
    AssignmentConflict,
    AssignmentNotFound,
    AssignmentTarget,
    Transfer,
)
from azs.application.organization import ScopeFilter
from azs.domain.access import Principal
from azs.infrastructure.models import (
    AuditEvent,
    Crew,
    CrewMember,
    Department,
    Maintenance,
    Management,
    Request,
    Station,
    StationAssignment,
    User,
)
from azs.infrastructure.organization import active_assignment, manager_scope, station_query


def _dto(
    row: StationAssignment, crew_name: str, specialist_name: str | None
) -> Assignment:
    return Assignment(
        row.id, row.crew_id, row.specialist_id, row.starts_at, row.ends_at,
        crew_name, specialist_name, row.created_by,
    )


def _describe(session: Session, row: StationAssignment) -> Assignment:
    crew_name, specialist_name = session.execute(
        select(Crew.name, User.display_name)
        .select_from(Crew).outerjoin(User, User.id == row.specialist_id)
        .where(Crew.id == row.crew_id)
    ).one()
    return _dto(row, crew_name, specialist_name)


def visible_crew_query(actor: Principal, crew_id: UUID):
    return (
        select(Crew.id).join(Department, Department.id == Crew.department_id)
        .join(Management, Management.id == Department.management_id)
        .where(Crew.id == crew_id, Crew.active.is_(True), Department.active.is_(True),
               Management.active.is_(True), manager_scope(actor))
    )


def eligible_specialists_query(crew_id: UUID):
    return (
        select(User.id, User.display_name).join(CrewMember, CrewMember.user_id == User.id)
        .where(CrewMember.crew_id == crew_id, CrewMember.active.is_(True),
               User.role_code == "specialist", User.status == "approved")
    )


def _ensure_station(session: Session, actor: Principal, station_id: UUID):
    if session.execute(station_query(actor, ScopeFilter()).where(
        Station.id == station_id
    )).first() is None:
        raise AssignmentNotFound()


def _current(session: Session, station_id: UUID):
    row = session.scalar(select(StationAssignment).where(
        StationAssignment.station_id == station_id, active_assignment()
    ))
    if row is None:
        raise AssignmentNotFound()
    return row


class SqlAlchemyAssignmentRepository:
    def __init__(self, engine: Engine) -> None:
        self._engine = engine

    def current(self, actor: Principal, station_id: UUID) -> Assignment:
        with Session(self._engine) as session:
            _ensure_station(session, actor, station_id)
            return _describe(session, _current(session, station_id))

    def history(self, actor: Principal, station_id: UUID) -> list[Assignment]:
        with Session(self._engine) as session:
            _ensure_station(session, actor, station_id)
            # Do not expose a previous assignment in a crew outside the actor's current scope.
            rows = session.execute(
                select(StationAssignment, Crew.name, User.display_name)
                .join(Crew, Crew.id == StationAssignment.crew_id)
                .outerjoin(User, User.id == StationAssignment.specialist_id)
                .join(Department, Department.id == Crew.department_id)
                .join(Management, Management.id == Department.management_id)
                .where(StationAssignment.station_id == station_id, manager_scope(actor))
                .order_by(StationAssignment.starts_at.desc()).limit(100)
            )
            return [_dto(row, crew_name, specialist_name) for row, crew_name, specialist_name in rows]

    def specialists(self, actor: Principal, crew_id: UUID) -> list[AssignmentTarget]:
        with Session(self._engine) as session:
            if session.scalar(visible_crew_query(actor, crew_id)) is None:
                raise AssignmentNotFound()
            return [
                AssignmentTarget(*row) for row in session.execute(
                    eligible_specialists_query(crew_id).order_by(User.display_name, User.id).limit(100)
                )
            ]

    def transfer(self, actor: Principal, station_id: UUID, command: Transfer) -> Assignment:
        with Session(self._engine) as session, session.begin():
            # Do not lock even a known station outside the actor's current scope.
            _ensure_station(session, actor, station_id)
            # Serialize all transfers for this station; future work writers must use this lock.
            if session.scalar(select(Station.id).where(
                Station.id == station_id
            ).with_for_update()) is None:
                raise AssignmentNotFound()
            _ensure_station(session, actor, station_id)
            current = _current(session, station_id)
            if current.id != command.expected_assignment_id:
                raise AssignmentConflict()
            if session.scalar(visible_crew_query(actor, command.crew_id)) is None:
                raise AssignmentNotFound()
            if session.execute(eligible_specialists_query(command.crew_id).where(
                User.id == command.specialist_id
            )).first() is None:
                raise AssignmentNotFound()
            if (current.crew_id, current.specialist_id) == (command.crew_id, command.specialist_id):
                return _describe(session, current)
            # Until the business policy for open work is agreed, do not move or orphan it.
            open_requests = select(Request.id).where(
                Request.station_id == station_id, Request.status.notin_(["closed", "cancelled"])
            ).exists()
            open_maintenance = select(Maintenance.id).where(
                Maintenance.station_id == station_id, Maintenance.status != "completed"
            ).exists()
            now = session.scalar(select(func.clock_timestamp()))
            other_future = select(StationAssignment.id).where(
                StationAssignment.station_id == station_id,
                StationAssignment.id != current.id,
                or_(StationAssignment.ends_at.is_(None), StationAssignment.ends_at > now),
            ).exists()
            if session.scalar(select(or_(open_requests, open_maintenance, other_future))):
                raise AssignmentConflict()
            old_id = current.id
            old_values = {"assignment_id": str(current.id), "crew_id": str(current.crew_id),
                          "specialist_id": str(current.specialist_id) if current.specialist_id else None}
            current.ends_at = now
            current.updated_by = actor.user_id
            session.flush()
            new = StationAssignment(
                station_id=station_id, crew_id=command.crew_id, specialist_id=command.specialist_id,
                starts_at=now, created_by=actor.user_id, updated_by=actor.user_id,
            )
            session.add(new)
            session.flush()
            session.add(AuditEvent(
                actor_id=actor.user_id, entity_type="station", entity_id=station_id,
                action="assignment.transfer", old_values=old_values,
                new_values={"assignment_id": str(new.id), "crew_id": str(new.crew_id),
                            "specialist_id": str(new.specialist_id)},
                description=f"Transfer from assignment {old_id}",
            ))
            return _describe(session, new)
