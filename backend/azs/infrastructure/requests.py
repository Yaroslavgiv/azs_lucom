from dataclasses import asdict
from datetime import UTC, datetime
from hashlib import sha256
from json import dumps
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import func, or_, select
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from azs.application.organization import Page, ScopeFilter
from azs.application.requests import (
    RequestAction,
    RequestComment,
    RequestConflict,
    RequestCreate,
    RequestDetail,
    RequestHistory,
    RequestNotFound,
    RequestView,
)
from azs.domain.access import Principal
from azs.domain.contracts import overdue
from azs.domain.request_workflow import InvalidTransition, next_status
from azs.infrastructure.assignments import eligible_specialists_query
from azs.infrastructure.contracts import apply_terms
from azs.infrastructure.models import (
    AuditEvent,
    Comment,
    Crew,
    Department,
    Notification,
    ReferenceValue,
    Request,
    RequestCommand,
    RequestStatusHistory,
    Station,
    StationAssignment,
    User,
    UserScope,
)
from azs.infrastructure.organization import active_assignment, station_query


def _view(row: Request) -> RequestView:
    return RequestView(
        overdue=overdue(row.status, row.due_at, datetime.now(UTC)),
        **{field: getattr(row, field) for field in RequestView.__dataclass_fields__ if field != "overdue"},
    )


def _visible(actor: Principal):
    stations = station_query(actor, ScopeFilter()).subquery()
    query = select(Request).join(stations, stations.c.id == Request.station_id)
    if actor.role == "specialist":
        query = query.where(Request.assignee_id == actor.user_id)
    return query


def _get(session: Session, actor: Principal, request_id: UUID) -> Request:
    row = session.scalar(_visible(actor).where(Request.id == request_id))
    if row is None:
        raise RequestNotFound()
    return row


def _station_lock(session: Session, actor: Principal, station_id: UUID) -> StationAssignment:
    def verify():
        if session.execute(station_query(actor, ScopeFilter()).where(Station.id == station_id)).first() is None:
            raise RequestNotFound()
    verify()
    session.scalar(select(Station.id).where(Station.id == station_id).with_for_update())
    verify()
    assignment = session.scalar(select(StationAssignment).where(
        StationAssignment.station_id == station_id, active_assignment()
    ))
    if assignment is None:
        raise RequestNotFound()
    return assignment


def _digest(target: UUID, command: RequestCreate | RequestAction) -> str:
    return sha256(dumps([str(target), asdict(command)], sort_keys=True, default=str).encode()).hexdigest()


def _replay(session: Session, actor: Principal, command_id: UUID, digest: str) -> RequestView | None:
    receipt = session.get(RequestCommand, command_id)
    if receipt is None:
        return None
    if receipt.actor_id != actor.user_id or receipt.payload_hash != digest:
        raise RequestConflict()
    return _view(_get(session, actor, receipt.request_id))


def _receipt(session: Session, actor: Principal, row: Request, command_id: UUID, digest: str) -> None:
    session.add(RequestCommand(id=command_id, actor_id=actor.user_id, request_id=row.id, payload_hash=digest))


def _history(session: Session, actor: Principal, row: Request, previous: str | None,
             action: str, reason: str | None) -> None:
    if previous != row.status:
        session.add(RequestStatusHistory(
            request_id=row.id, actor_id=actor.user_id, previous_status=previous,
            new_status=row.status, reason=reason,
        ))
    session.add(AuditEvent(
        actor_id=actor.user_id, entity_type="request", entity_id=row.id,
        action="request." + action, old_values={"status": previous} if previous else None,
        new_values={"status": row.status, "version": row.version, "station_id": str(row.station_id)},
    ))


def _notify_exception(session: Session, row: Request, assignment: StationAssignment) -> None:
    department = session.get(Department, session.get(Crew, assignment.crew_id).department_id)
    managers = session.scalars(
        select(User.id).join(UserScope, UserScope.user_id == User.id)
        .where(User.role_code == "manager", User.status == "approved",
               or_(UserScope.management_id == department.management_id,
                   UserScope.department_id == department.id)).distinct()
    )
    for manager in managers:
        session.add(Notification(
            recipient_id=manager, request_id=row.id, station_id=row.station_id,
            event_type="request.assignment_exception", dedup_key=f"request.assignment_exception:{row.id}",
        ))


class SqlAlchemyRequestRepository:
    def __init__(self, engine: Engine, zone: ZoneInfo | None = None):
        self._zone = zone or ZoneInfo("UTC")
        self._engine = engine

    def list(self, actor: Principal, station_id: UUID, limit: int, offset: int) -> Page[RequestView]:
        query = _visible(actor).where(Request.station_id == station_id)
        with Session(self._engine) as session:
            if session.execute(station_query(actor, ScopeFilter()).where(
                Station.id == station_id
            )).first() is None:
                raise RequestNotFound()
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.scalars(query.order_by(Request.created_at.desc(), Request.id).limit(limit).offset(offset))
            return Page([_view(row) for row in rows], total)

    def detail(self, actor: Principal, request_id: UUID) -> RequestDetail:
        with Session(self._engine) as session:
            row = _get(session, actor, request_id)
            history = session.execute(select(
                RequestStatusHistory.previous_status, RequestStatusHistory.new_status,
                RequestStatusHistory.reason, RequestStatusHistory.actor_id, RequestStatusHistory.occurred_at,
            ).where(RequestStatusHistory.request_id == row.id).order_by(
                RequestStatusHistory.occurred_at, RequestStatusHistory.id
            )).all()
            comments = session.execute(select(
                Comment.body, Comment.author_id, Comment.purpose, Comment.created_at,
            ).where(Comment.request_id == row.id).order_by(Comment.created_at, Comment.id)).all()
            return RequestDetail(_view(row), [RequestHistory(*x) for x in history],
                                 [RequestComment(*x) for x in comments])

    def create(self, actor: Principal, station_id: UUID, command: RequestCreate) -> RequestView:
        digest = _digest(station_id, command)
        try:
            with Session(self._engine) as session, session.begin():
                assignment = _station_lock(session, actor, station_id)
                replay = _replay(session, actor, command.command_id, digest)
                if replay is not None:
                    return replay
                category = session.get(ReferenceValue, command.category_id, with_for_update={"read":True})
                if category is None or not category.active or category.kind != "request_category":
                    raise RequestConflict()
                assignee = assignment.specialist_id
                if assignee is not None and session.execute(
                    eligible_specialists_query(assignment.crew_id).where(User.id == assignee)
                ).first() is None:
                    assignee = None
                if actor.role == "specialist" and assignee != actor.user_id:
                    raise RequestNotFound()
                row = Request(
                    station_id=station_id, assignment_id=assignment.id, assignee_id=assignee,
                    category_id=category.id, description=command.description,
                    status="new" if assignee else "assignment_exception",
                    created_by=actor.user_id, updated_by=actor.user_id,
                )
                apply_terms(session, row, category.code, self._zone)
                session.add(row)
                session.flush()
                _receipt(session, actor, row, command.command_id, digest)
                _history(session, actor, row, None, "create", None)
                if assignee is None:
                    _notify_exception(session, row, assignment)
                return _view(row)
        except IntegrityError:
            raise RequestConflict() from None

    def execute(self, actor: Principal, request_id: UUID, command: RequestAction) -> RequestView:
        digest = _digest(request_id, command)
        try:
            with Session(self._engine) as session, session.begin():
                row = _get(session, actor, request_id)
                _station_lock(session, actor, row.station_id)
                # Re-read after station lock before enforcing version/authorization.
                session.expire(row)
                row = _get(session, actor, request_id)
                replay = _replay(session, actor, command.command_id, digest)
                if replay is not None:
                    return replay
                if row.version != command.expected_version:
                    raise RequestConflict()
                previous = row.status
                try:
                    row.status = next_status(actor.role, previous, command.action, command.text)
                except InvalidTransition:
                    raise RequestConflict() from None
                if command.action == "submit":
                    row.result = command.text
                elif command.action == "start" and row.started_at is None:
                    row.started_at = session.scalar(select(func.now()))
                elif row.status in {"closed", "cancelled"}:
                    row.closed_at = session.scalar(select(func.now()))
                if command.text and command.action in {"comment", "return", "cancel"}:
                    session.add(Comment(request_id=row.id, author_id=actor.user_id,
                                        purpose=command.action, body=command.text))
                row.updated_by = actor.user_id
                # Comment-only operations must increment the version as well.
                row.version += 1
                session.flush()
                _receipt(session, actor, row, command.command_id, digest)
                _history(session, actor, row, previous, command.action, command.text)
                return _view(row)
        except IntegrityError:
            raise RequestConflict() from None
