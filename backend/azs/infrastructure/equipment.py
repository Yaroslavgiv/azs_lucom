from contextlib import contextmanager
from dataclasses import asdict
from uuid import UUID, uuid4

from sqlalchemy import func, select
from sqlalchemy.engine import Engine
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from azs.application.equipment import (
    EquipmentCard,
    EquipmentConflict,
    EquipmentNotFound,
    Fields,
    HistoryEntry,
    RecordEvent,
)
from azs.application.organization import Page, ScopeFilter
from azs.domain.access import Principal
from azs.infrastructure.models import (
    AuditEvent,
    Equipment,
    EquipmentHistory,
    Maintenance,
    ReferenceValue,
    Request,
    Station,
    User,
)
from azs.infrastructure.organization import station_query


def _visible(actor: Principal, station: UUID):
    return (
        station_query(actor, ScopeFilter())
        .where(Station.id == station)
        .with_only_columns(Station.id)
    )


def _require_station(db: Session, actor: Principal, station: UUID):
    if db.scalar(_visible(actor, station)) is None:
        raise EquipmentNotFound()


@contextmanager
def _write(engine: Engine, actor: Principal, station: UUID):
    try:
        with Session(engine) as db, db.begin():
            _require_station(db, actor, station)
            db.scalar(select(Station.id).where(Station.id == station).with_for_update())
            _require_station(db, actor, station)
            yield db
    except IntegrityError:
        raise EquipmentConflict() from None


def _fields(row: Equipment) -> Fields:
    return Fields(row.category_id, row.model, row.quantity, row.serial_number, row.condition)


def _snapshot(row: Equipment, category: str) -> dict:
    return {**asdict(_fields(row)), "category_id": str(row.category_id), "category_name": category}


def _card(row: Equipment, category: str) -> EquipmentCard:
    return EquipmentCard(
        **asdict(_fields(row)),
        id=row.id,
        station_id=row.station_id,
        category_name=category,
        version=row.version,
        updated_at=row.updated_at,
        updated_by=row.updated_by,
    )


def _entry(row: EquipmentHistory, model: str, actor: str | None) -> HistoryEntry:
    return HistoryEntry(
        row.id,
        row.equipment_id,
        model,
        actor,
        row.occurred_at,
        row.event_type,
        row.details,
        row.request_id,
        row.maintenance_id,
    )


def _item(db: Session, station: UUID, item: UUID):
    row = db.scalar(
        select(Equipment).where(
            Equipment.id == item, Equipment.station_id == station, Equipment.active
        )
    )
    if row is None:
        raise EquipmentNotFound()
    return row


def _history(
    db: Session,
    actor: Principal,
    row: Equipment,
    kind: str,
    details: dict,
    event: RecordEvent | None = None,
) -> EquipmentHistory:
    entry = EquipmentHistory(
        id=event.id if event else uuid4(),
        actor_id=actor.user_id,
        station_id=row.station_id,
        equipment_id=row.id,
        event_type=kind,
        details=details,
        request_id=event.request_id if event else None,
        maintenance_id=event.maintenance_id if event else None,
        occurred_at=func.clock_timestamp(),
    )
    db.add(entry)
    db.add(
        AuditEvent(
            actor_id=actor.user_id,
            entity_type="equipment",
            entity_id=row.id,
            action=f"equipment.{kind}",
            old_values=details["before"],
            new_values={
                "history_id": str(entry.id),
                "version": row.version,
                "station_id": str(row.station_id),
                "fields": details["after"],
            },
        )
    )
    db.flush()
    return entry


def _links(db: Session, actor: Principal, station: UUID, event: RecordEvent):
    if (
        event.request_id is not None
        and db.scalar(
            select(Request.id).where(
                Request.station_id == station,
                Request.id == event.request_id,
                Request.assignee_id == actor.user_id,
            )
        )
        is None
    ):
        raise EquipmentNotFound()
    if (
        event.maintenance_id is not None
        and db.scalar(
            select(Maintenance.id).where(
                Maintenance.station_id == station,
                Maintenance.id == event.maintenance_id,
                Maintenance.assignee_id == actor.user_id,
                Maintenance.status == "completed",
            )
        )
        is None
    ):
        raise EquipmentNotFound()


class SqlEquipmentRepository:
    def __init__(self, engine: Engine):
        self.engine = engine

    def items(
        self, actor: Principal, station: UUID, limit: int, offset: int
    ) -> Page[EquipmentCard]:
        with Session(self.engine) as db:
            _require_station(db, actor, station)
            query = (
                select(Equipment, ReferenceValue.name)
                .join(ReferenceValue, ReferenceValue.id == Equipment.category_id)
                .where(Equipment.station_id.in_(_visible(actor, station)), Equipment.active)
            )
            total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = db.execute(
                query.order_by(Equipment.model, Equipment.id).offset(offset).limit(limit)
            )
            return Page([_card(row, name) for row, name in rows], total)

    def history(
        self, actor: Principal, station: UUID, item: UUID | None, limit: int, offset: int
    ) -> Page[HistoryEntry]:
        with Session(self.engine) as db:
            _require_station(db, actor, station)
            query = (
                select(EquipmentHistory, Equipment.model, User.display_name)
                .select_from(EquipmentHistory)
                .join(Equipment, Equipment.id == EquipmentHistory.equipment_id)
                .outerjoin(User, User.id == EquipmentHistory.actor_id)
                .where(EquipmentHistory.station_id.in_(_visible(actor, station)))
            )
            if item is not None:
                _item(db, station, item)
                query = query.where(EquipmentHistory.equipment_id == item)
            total = db.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = db.execute(
                query.order_by(EquipmentHistory.occurred_at.desc(), EquipmentHistory.id)
                .offset(offset)
                .limit(limit)
            )
            return Page([_entry(*row) for row in rows], total)

    def save(
        self, actor: Principal, station: UUID, item: UUID, fields: Fields, expected: int | None
    ) -> EquipmentCard:
        with _write(self.engine, actor, station) as db:
            before = None
            if expected is None:
                row = db.get(Equipment, item)
                if row is not None:
                    if (
                        row.station_id == station
                        and row.created_by == actor.user_id
                        and row.active
                        and row.version == 1
                        and _fields(row) == fields
                    ):
                        return _card(row, db.get(ReferenceValue, row.category_id).name)
                    raise EquipmentConflict()
                row = Equipment(id=item, station_id=station, created_by=actor.user_id)
            else:
                row = _item(db, station, item)
                if row.version != expected:
                    if (
                        row.version == expected + 1
                        and row.updated_by == actor.user_id
                        and _fields(row) == fields
                    ):
                        return _card(row, db.get(ReferenceValue, row.category_id).name)
                    raise EquipmentConflict()
                previous = db.get(ReferenceValue, row.category_id)
                if _fields(row) == fields:
                    return _card(row, previous.name)
                before = _snapshot(row, previous.name)
            category = db.get(
                ReferenceValue,
                fields.category_id,
                populate_existing=True,
                with_for_update={"read": True},
            )
            if category is None or category.kind != "equipment" or not category.active:
                raise EquipmentConflict()
            for field, value in asdict(fields).items():
                setattr(row, field, value)
            row.updated_by = actor.user_id
            db.add(row)
            db.flush()
            _history(
                db,
                actor,
                row,
                "change",
                {"before": before, "after": _snapshot(row, category.name), "note": None},
            )
            return _card(row, category.name)

    def record(
        self, actor: Principal, station: UUID, item: UUID, event: RecordEvent
    ) -> HistoryEntry:
        with _write(self.engine, actor, station) as db:
            row = _item(db, station, item)
            _links(db, actor, station, event)
            details = {"before": None, "after": None, "note": event.note}
            entry = db.get(EquipmentHistory, event.id)
            if entry is not None:
                if (
                    entry.actor_id != actor.user_id
                    or entry.equipment_id != item
                    or entry.station_id != station
                    or entry.event_type != event.event_type
                    or entry.request_id != event.request_id
                    or entry.maintenance_id != event.maintenance_id
                    or entry.details != details
                ):
                    raise EquipmentConflict()
            else:
                entry = _history(db, actor, row, event.event_type, details, event)
            return _entry(entry, row.model, db.get(User, actor.user_id).display_name)
