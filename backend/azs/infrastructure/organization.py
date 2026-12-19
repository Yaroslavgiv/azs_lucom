from uuid import UUID

from sqlalchemy import and_, false, func, or_, select, true
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.organization import CrewSummary, Page, ScopeFilter, StationSummary
from azs.domain.access import Principal
from azs.infrastructure.models import (
    Crew,
    CrewMember,
    Department,
    Management,
    Region,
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
    def __init__(self, engine: Engine) -> None:
        self._engine = engine

    def stations(
        self, principal: Principal, filters: ScopeFilter, limit: int, offset: int,
    ) -> Page[StationSummary]:
        query = station_query(principal, filters)
        with Session(self._engine) as session:
            total = session.scalar(select(func.count()).select_from(query.subquery())) or 0
            rows = session.execute(query.order_by(Station.number, Station.id).limit(limit)
                                   .offset(offset)).mappings()
            return Page([StationSummary(**row) for row in rows], total)

    def station(self, principal: Principal, station_id: UUID) -> StationSummary | None:
        with Session(self._engine) as session:
            row = session.execute(station_query(principal, ScopeFilter()).where(
                Station.id == station_id
            )).mappings().one_or_none()
            return StationSummary(**row) if row is not None else None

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
