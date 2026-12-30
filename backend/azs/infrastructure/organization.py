from datetime import date
from uuid import UUID
from zoneinfo import ZoneInfo

from sqlalchemy import and_, false, func, or_, select, true
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.organization import (
    Attention,
    CrewSummary,
    Page,
    ScopeFilter,
    StationCounts,
    StationSummary,
)
from azs.domain.access import Principal
from azs.domain.maintenance import marker_color, period
from azs.infrastructure.models import (
    Crew,
    CrewMember,
    Department,
    Maintenance,
    Management,
    Region,
    Request,
    Station,
    StationAssignment,
    UserScope,
)


def manager_scope(principal: Principal):
    if principal.role != "manager":
        return false()
    return select(UserScope.id).where(
        UserScope.user_id == principal.user_id,
        or_(UserScope.management_id == Management.id, UserScope.department_id == Department.id),
    ).correlate(Management, Department).exists()


def active_assignment():
    return and_(
        StationAssignment.starts_at <= func.now(),
        or_(StationAssignment.ends_at.is_(None), StationAssignment.ends_at > func.now()),
    )


def station_scope(principal: Principal):
    if principal.role == "manager":
        return manager_scope(principal)
    if principal.role == "specialist":
        active_member = select(CrewMember.id).where(
            CrewMember.crew_id == Crew.id,
            CrewMember.user_id == principal.user_id,
            CrewMember.active.is_(True),
        ).correlate(Crew).exists()
        return and_(StationAssignment.specialist_id == principal.user_id, active_member)
    return false()


def scope_filters(filters: ScopeFilter):
    return and_(
        Management.id == filters.management_id if filters.management_id else true(),
        Department.id == filters.department_id if filters.department_id else true(),
        Crew.id == filters.crew_id if filters.crew_id else true(),
    )


def station_query(principal: Principal, filters: ScopeFilter):
    """Reusable station scope for detail, lists, and later work/report queries."""
    return (
        select(
            Station.id, Station.number, Station.name, Station.address,
            Management.id.label("management_id"), Department.id.label("department_id"),
            Crew.id.label("crew_id"), Station.region_id, Region.name.label("region_name"),
            Station.latitude, Station.longitude,
        )
        .join(StationAssignment, StationAssignment.station_id == Station.id)
        .join(Crew, Crew.id == StationAssignment.crew_id)
        .join(Department, Department.id == Crew.department_id)
        .join(Management, Management.id == Department.management_id)
        .join(Region, Region.id == Station.region_id)
        .where(
            active_assignment(), Station.active.is_(True), Region.active.is_(True),
            Crew.active.is_(True), Department.active.is_(True), Management.active.is_(True),
            station_scope(principal), scope_filters(filters),
            Station.region_id == filters.region_id if filters.region_id else true(),
        )
    )


class SqlAlchemyOrganizationRepository:
    def __init__(self, engine: Engine, zone: ZoneInfo | None = None) -> None:
        self._engine = engine
        self._zone = zone or ZoneInfo("UTC")

    def _summaries(self, session, principal, filters):
        month = period(session.scalar(select(func.now())), self._zone)
        previous = (month - date.resolution).replace(day=1)
        def work(condition):
            return select(Request.id).where(
                Request.station_id == Station.id, Request.status.notin_(["closed", "cancelled"]),
                condition,
            ).correlate(Station).exists()

        def cycle(key, condition):
            return select(Maintenance.id).where(
                Maintenance.station_id == Station.id, Maintenance.period_month == key, condition
            ).correlate(Station).exists()

        return station_query(principal, filters).add_columns(
            Management.name.label("management_name"), Department.name.label("department_name"),
            Crew.name.label("crew_name"),
            work(true()).label("open"),
            cycle(month, Maintenance.status == "pending").label("pending"),
            cycle(previous, Maintenance.status != "completed").label("missed"),
            cycle(month, Maintenance.status == "completed").label("completed"),
            work(Request.critical).label("critical"),
            work(Request.due_at < func.now()).label("late"),
        )

    @staticmethod
    def _summary(row) -> StationSummary:
        values = dict(row)
        values.pop("pending")
        values.pop("open")
        flags = {key: values.pop(key) for key in ("missed", "completed", "critical", "late")}
        return StationSummary(**values, marker_color=marker_color(**flags))

    def overview(self, principal: Principal, filters: ScopeFilter) -> StationCounts:
        with Session(self._engine) as session:
            flags = self._summaries(session, principal, filters).subquery()
            counts = select(*[
                func.count().filter(flags.c[key]).label(key)
                for key in StationCounts.__dataclass_fields__
            ])
            return StationCounts(**session.execute(counts).mappings().one())

    def stations(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
        attention: Attention | None = None,
    ) -> Page[StationSummary]:
        with Session(self._engine) as session:
            query = self._summaries(session, principal, filters)
            if attention:
                query = query.where(query.selected_columns[attention])
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.execute(query.order_by(Station.created_at.desc(), Station.id).limit(limit)
                                   .offset(offset)).mappings()
            return Page([self._summary(row) for row in rows], total)

    def station(self, principal: Principal, station_id: UUID) -> StationSummary | None:
        with Session(self._engine) as session:
            row = session.execute(self._summaries(session, principal, ScopeFilter()).where(
                Station.id == station_id
            )).mappings().one_or_none()
            return self._summary(row) if row is not None else None

    def crews(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
    ) -> Page[CrewSummary]:
        allowed = station_query(principal, filters).subquery()
        counts = select(allowed.c.crew_id, func.count().label("n")).group_by(
            allowed.c.crew_id
        ).subquery()
        query = (
            select(
                Crew.id, Crew.name, Department.id.label("department_id"),
                Department.name.label("department_name"),
                Management.id.label("management_id"), Management.name.label("management_name"),
                func.coalesce(counts.c.n, 0).label("station_count"),
            )
            .join(Department, Department.id == Crew.department_id)
            .join(Management, Management.id == Department.management_id)
            .outerjoin(counts, counts.c.crew_id == Crew.id)
            .where(
                Crew.active.is_(True), Department.active.is_(True), Management.active.is_(True),
                manager_scope(principal), scope_filters(filters),
            )
        )
        with Session(self._engine) as session:
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.execute(query.order_by(
                Management.code, Department.code, Crew.code, Crew.id
            ).limit(limit).offset(offset)).mappings()
            return Page([CrewSummary(**row) for row in rows], total)
