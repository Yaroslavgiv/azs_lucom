from datetime import date, datetime
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import and_, func, select, text
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session, aliased

from azs.application.maintenance import (
    Cycle,
    Journal,
    MaintenanceConflict,
    MaintenanceFilter,
    MaintenanceNotFound,
)
from azs.domain.access import Principal
from azs.domain.maintenance import period
from azs.infrastructure.models import (
    AuditEvent,
    Maintenance,
    Station,
    StationAssignment,
    User,
)
from azs.infrastructure.organization import station_query

# Each transition and its audit event are committed together. Only lock stations
# missing a cycle, in a stable order shared by concurrent schedulers.
_CLOSE = text("""
WITH closed AS (
    UPDATE maintenance SET status='overdue', version=version+1,
        updated_at=now(), updated_by=NULL
    WHERE status='pending' AND period_month < :month
    RETURNING id, period_month, version
)
INSERT INTO audit_events (id,entity_type,entity_id,action,old_values,new_values)
SELECT gen_random_uuid(),'maintenance',id,'maintenance.overdue',
       jsonb_build_object('status','pending'),
       jsonb_build_object('status','overdue','period_month',period_month,'version',version)
FROM closed
""")

_OPEN = text("""
WITH opened AS (
    INSERT INTO maintenance (id, station_id, period_month, assignment_id, assignee_id)
    SELECT gen_random_uuid(), s.id, :month, a.id, u.id
    FROM stations s
    LEFT JOIN station_assignments a ON a.station_id=s.id AND a.starts_at <= statement_timestamp()
        AND (a.ends_at IS NULL OR a.ends_at > statement_timestamp())
    LEFT JOIN crew_members cm ON cm.crew_id=a.crew_id AND cm.user_id=a.specialist_id AND cm.active
    LEFT JOIN users u ON u.id=cm.user_id AND u.status='approved' AND u.role_code='specialist'
    WHERE s.id = ANY(:ids) AND s.active
    ON CONFLICT (station_id, period_month) DO NOTHING
    RETURNING id, station_id, period_month,assignee_id
)
INSERT INTO audit_events (id,entity_type,entity_id,action,new_values)
SELECT gen_random_uuid(),'maintenance',id,'maintenance.open',
       jsonb_build_object('status','pending','station_id',station_id,
                          'period_month',period_month,'assignee_id',assignee_id)
FROM opened
""")


def _cycles(actor: Principal, filters: MaintenanceFilter):
    visible = (
        station_query(actor, filters.scope)
        .add_columns(StationAssignment.id.label("assignment_id"))
        .subquery()
    )
    assignee, author = aliased(User), aliased(User)
    query = (
        select(
            Maintenance,
            visible.c.assignment_id,
            visible.c.number,
            visible.c.name,
            visible.c.region_id,
            visible.c.region_name,
            visible.c.address,
            assignee.display_name,
            author.display_name,
        )
        .join(visible, visible.c.id == Maintenance.station_id)
        .outerjoin(assignee, assignee.id == Maintenance.assignee_id)
        .outerjoin(author, author.id == Maintenance.completed_by)
    )
    if actor.role == "specialist":
        query = query.where(Maintenance.assignee_id == actor.user_id)
    for field, value in (
        (Maintenance.station_id, filters.station_id),
        (Maintenance.assignee_id, filters.assignee_id),
        (Maintenance.status, filters.status),
        (Maintenance.period_month, filters.month),
    ):
        if value is not None:
            query = query.where(field == value)
    return query


def _view(row, actor: Principal, month: date) -> Cycle:
    cycle, current, number, name, region_id, region, address, assignee, author = row
    writable = (
        actor.role == "specialist"
        and "maintenance.complete" in actor.permissions
        and cycle.assignee_id == actor.user_id
        and cycle.assignment_id == current
        and cycle.period_month == month
        and cycle.status == "pending"
    )
    return Cycle(
        cycle.id,
        cycle.station_id,
        number,
        name,
        region_id,
        region,
        address,
        cycle.period_month,
        cycle.status,
        cycle.assignee_id,
        assignee,
        cycle.completed_at,
        cycle.completed_by,
        author,
        cycle.version,
        writable,
    )


class SqlAlchemyMaintenanceRepository:
    def __init__(self, engine: Engine, zone: ZoneInfo):
        self.engine = engine
        self.zone = zone

    def rollover(self, instant: datetime | None = None) -> tuple[int, int]:
        """Run at startup and periodically. Recheck after locking against assignment transfers."""
        with Session(self.engine) as session, session.begin():
            if not session.scalar(select(func.pg_try_advisory_xact_lock(22001))):
                return 0, 0
            month = period(instant or session.scalar(select(func.clock_timestamp())), self.zone)
            closed = session.execute(_CLOSE, {"month": month}).rowcount
            missing = (
                ~select(Maintenance.id)
                .where(
                    and_(
                        Maintenance.station_id == Station.id,
                        Maintenance.period_month == month,
                    )
                )
                .exists()
            )
            ids = session.scalars(
                select(Station.id)
                .where(Station.active, missing)
                .order_by(Station.id)
                .limit(1000)
                .with_for_update(skip_locked=True)
            ).all()
            opened = session.execute(_OPEN, {"ids": ids, "month": month}).rowcount if ids else 0
            return opened, closed

    def journal(
        self, actor: Principal, filters: MaintenanceFilter, limit: int, offset: int
    ) -> Journal:
        query = _cycles(actor, filters)
        with Session(self.engine) as session:
            month = period(session.scalar(select(func.now())), self.zone)
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.execute(
                query.order_by(
                    Maintenance.period_month.desc(), Maintenance.station_id, Maintenance.id
                )
                .limit(limit)
                .offset(offset)
            )
            return Journal([_view(row, actor, month) for row in rows], total, month)

    def complete(self, actor: Principal, cycle_id: UUID, version: int) -> Cycle:
        query = _cycles(actor, MaintenanceFilter()).where(Maintenance.id == cycle_id)
        with Session(self.engine) as session, session.begin():
            station_id = session.scalar(query.with_only_columns(Maintenance.station_id))
            if station_id is None:
                raise MaintenanceNotFound()
            session.scalar(select(Station.id).where(Station.id == station_id).with_for_update())
            # Re-read scope and current assignment after the station lock.
            row = session.execute(query.with_for_update(of=Maintenance)).one_or_none()
            if row is None:
                raise MaintenanceNotFound()
            now = session.scalar(select(func.clock_timestamp()))
            month = period(now, self.zone)
            cycle = row[0]
            current = _view(row, actor, month)
            if (
                cycle.status == "completed"
                and cycle.completed_by == actor.user_id
                and cycle.version == version + 1
            ):
                return current
            if not current.can_complete or cycle.version != version:
                raise MaintenanceConflict()
            cycle.status = "completed"
            cycle.completed_at = now
            cycle.completed_by = cycle.updated_by = actor.user_id
            session.flush()
            session.add(
                AuditEvent(
                    actor_id=actor.user_id,
                    entity_type="maintenance",
                    entity_id=cycle.id,
                    action="maintenance.complete",
                    old_values={"status": "pending", "version": version},
                    new_values={
                        "status": cycle.status,
                        "version": cycle.version,
                        "completed_at": now.isoformat(),
                        "station_id": str(station_id),
                    },
                )
            )
            return _view(session.execute(query).one(), actor, month)
