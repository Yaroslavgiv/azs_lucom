from dataclasses import asdict
from uuid import UUID

from sqlalchemy import func, or_, select
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from azs.application.organization import ScopeFilter
from azs.application.stations import (
    NewStation,
    RegionOption,
    StationCard,
    StationConflict,
    StationFields,
    StationNotFound,
)
from azs.domain.access import AccessDenied, Principal
from azs.infrastructure.assignments import eligible_specialists_query, visible_crew_query
from azs.infrastructure.models import (
    AuditEvent,
    Maintenance,
    Region,
    Request,
    Station,
    StationAssignment,
    User,
)
from azs.infrastructure.organization import active_assignment, station_query


def _card_query(actor: Principal, station_id: UUID):
    visible = station_query(actor, ScopeFilter()).where(Station.id == station_id).subquery()
    return (
        select(
            Station.id, Station.number, Station.name, Station.address,
            Station.latitude, Station.longitude, Station.region_id, Region.name.label("region_name"),
            Station.manager_contact, Station.version, visible.c.crew_id,
            StationAssignment.specialist_id, Station.active,
        )
        .join(visible, visible.c.id == Station.id)
        .join(Region, Region.id == Station.region_id)
        .join(StationAssignment, StationAssignment.station_id == Station.id)
        .where(active_assignment())
    )


def _read_card(session: Session, actor: Principal, station_id: UUID) -> StationCard:
    row = session.execute(_card_query(actor, station_id)).mappings().one_or_none()
    if row is None:
        raise StationNotFound()
    return StationCard(**row)


def _values(card: StationCard) -> dict:
    return {key: str(value) if isinstance(value, UUID) else value
            for key, value in asdict(card).items()}


def _audit(session: Session, actor: Principal, action: str, station_id: UUID,
           before: dict | None, after: dict) -> None:
    session.add(AuditEvent(
        actor_id=actor.user_id, entity_type="station", entity_id=station_id,
        action=action, old_values=before, new_values=after,
    ))


def _require_manager(actor: Principal) -> None:
    if actor.role != "manager":
        raise AccessDenied()


def _lock_catalog(session: Session) -> None:
    # Serializes low-frequency catalogue mutations and prevents concurrent near duplicates.
    session.execute(select(func.pg_advisory_xact_lock(18372649)))


def _region(session: Session, region_id: UUID) -> None:
    if session.scalar(select(Region.id).where(Region.id == region_id, Region.active.is_(True))) is None:
        raise StationNotFound()


def _normalized(column):
    return func.lower(func.regexp_replace(func.btrim(column), r"\s+", " ", "g"))


def _ensure_not_duplicate(session: Session, fields: StationFields,
                          excluding: UUID | None = None) -> None:
    # Spherical distance handles high latitudes and the antimeridian.
    lat, lng = func.radians(Station.latitude), func.radians(Station.longitude)
    target_lat, target_lng = func.radians(fields.latitude), func.radians(fields.longitude)
    cosine = (func.sin(lat) * func.sin(target_lat)
              + func.cos(lat) * func.cos(target_lat) * func.cos(lng - target_lng))
    distance = 6371000 * func.acos(func.least(1.0, func.greatest(-1.0, cosine)))
    query = select(Station.id).where(or_(
        _normalized(Station.number) == _normalized(fields.number),
        _normalized(Station.address) == _normalized(fields.address),
        (Station.latitude.is_not(None) & Station.longitude.is_not(None) & (distance <= 50)),
    )).limit(1)
    if excluding is not None:
        query = query.where(Station.id != excluding)
    # Generic conflict avoids disclosing the identity or location of an out-of-scope station.
    if session.scalar(query) is not None:
        raise StationConflict()


def _station_lock(session: Session, actor: Principal, station_id: UUID,
                  expected_version: int) -> tuple[Station, StationCard]:
    _read_card(session, actor, station_id)
    row = session.get(Station, station_id, with_for_update=True)
    if row is None:
        raise StationNotFound()
    before = _read_card(session, actor, station_id)
    if row.version != expected_version:
        raise StationConflict()
    return row, before


def _set_fields(row: Station, fields: StationFields) -> None:
    row.number = fields.number
    row.name = fields.name
    row.address = fields.address
    row.latitude = fields.latitude
    row.longitude = fields.longitude
    row.region_id = fields.region_id
    row.manager_contact = fields.manager_contact


class SqlAlchemyStationRepository:
    def __init__(self, engine: Engine) -> None:
        self._engine = engine

    def card(self, actor: Principal, station_id: UUID) -> StationCard:
        with Session(self._engine) as session:
            return _read_card(session, actor, station_id)

    def regions(self, actor: Principal) -> list[RegionOption]:
        _require_manager(actor)
        with Session(self._engine) as session:
            return [RegionOption(*row) for row in session.execute(
                select(Region.id, Region.name).where(Region.active.is_(True))
                .order_by(Region.name, Region.id).limit(500)
            )]

    def create(self, actor: Principal, command: NewStation) -> StationCard:
        _require_manager(actor)
        try:
            with Session(self._engine) as session, session.begin():
                _lock_catalog(session)
                if session.scalar(visible_crew_query(actor, command.crew_id)) is None:
                    raise StationNotFound()
                if session.execute(eligible_specialists_query(command.crew_id).where(
                    User.id == command.specialist_id
                )).first() is None:
                    raise StationNotFound()
                _region(session, command.fields.region_id)
                _ensure_not_duplicate(session, command.fields)
                row = Station(created_by=actor.user_id, updated_by=actor.user_id)
                _set_fields(row, command.fields)
                session.add(row)
                session.flush()
                session.add(StationAssignment(
                    station_id=row.id, crew_id=command.crew_id, specialist_id=command.specialist_id,
                    starts_at=session.scalar(select(func.now())),
                    created_by=actor.user_id, updated_by=actor.user_id,
                ))
                session.flush()
                result = _read_card(session, actor, row.id)
                _audit(session, actor, "station.create", row.id, None,
                       _values(result) | {"input_method": command.fields.input_method})
                return result
        except IntegrityError:
            raise StationConflict() from None

    def update(self, actor: Principal, station_id: UUID, fields: StationFields,
               expected_version: int) -> StationCard:
        _require_manager(actor)
        try:
            with Session(self._engine) as session, session.begin():
                _lock_catalog(session)
                row, before = _station_lock(session, actor, station_id, expected_version)
                _region(session, fields.region_id)
                _ensure_not_duplicate(session, fields, excluding=station_id)
                _set_fields(row, fields)
                row.updated_by = actor.user_id
                session.flush()
                result = _read_card(session, actor, station_id)
                if result != before:
                    _audit(session, actor, "station.update", station_id, _values(before),
                           _values(result) | {"input_method": fields.input_method})
                return result
        except IntegrityError:
            raise StationConflict() from None

    def archive(self, actor: Principal, station_id: UUID, expected_version: int) -> None:
        _require_manager(actor)
        with Session(self._engine) as session, session.begin():
            _lock_catalog(session)
            row, before = _station_lock(session, actor, station_id, expected_version)
            now = session.scalar(select(func.clock_timestamp()))
            current = session.scalar(select(StationAssignment).where(
                StationAssignment.station_id == station_id, active_assignment()
            ))
            if current is None:
                raise StationNotFound()
            if current.ends_at is not None:
                raise StationConflict()
            future = select(StationAssignment.id).where(
                StationAssignment.station_id == station_id, StationAssignment.starts_at > now
            ).exists()
            pending = select(Request.id).where(
                Request.station_id == station_id, Request.status.notin_(["closed", "cancelled"])
            ).exists()
            maintenance = select(Maintenance.id).where(
                Maintenance.station_id == station_id, Maintenance.status != "completed"
            ).exists()
            if session.scalar(select(or_(future, pending, maintenance))):
                raise StationConflict()
            row.active = False
            row.updated_by = actor.user_id
            current.ends_at = now
            current.updated_by = actor.user_id
            session.flush()
            _audit(session, actor, "station.archive", station_id, _values(before),
                   _values(before) | {"active": False, "version": row.version})
