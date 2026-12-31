from datetime import datetime
from zoneinfo import ZoneInfo

from sqlalchemy import func, select
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.reports import EquipmentRow, ReportFilter, ReportKind, ReportPage, RequestRow
from azs.domain.access import Principal
from azs.infrastructure.models import Equipment, ReferenceValue, Region, Request, User
from azs.infrastructure.organization import station_query


class SqlReportRepository:
    def __init__(self, engine: Engine, zone: ZoneInfo):
        self.engine = engine
        self.zone = zone

    def page(
        self, actor: Principal, kind: ReportKind, filters: ReportFilter, limit: int, offset: int
    ) -> ReportPage:
        stations = (
            station_query(actor, filters.scope)
            .add_columns(Region.code.label("region_code"))
            .subquery()
        )
        station = stations.c
        requests = kind == "requests"
        entity = Request if requests else Equipment
        timestamp = Request.created_at if requests else Equipment.updated_at
        query = (
            select(
                entity.id,
                entity.version,
                entity.station_id,
                station.number.label("station_number"),
                station.name.label("station_name"),
                station.address,
                station.region_id,
                station.region_name,
                station.region_code,
                ReferenceValue.name.label("category"),
                timestamp.label("recorded_at"),
            )
            .select_from(entity)
            .join(stations, station.id == entity.station_id)
            .join(ReferenceValue, ReferenceValue.id == entity.category_id)
        )
        if requests:
            row_type = RequestRow
            query = query.outerjoin(User, User.id == Request.assignee_id).add_columns(
                Request.description,
                Request.status,
                Request.assignee_id,
                User.display_name.label("assignee_name"),
                Request.critical,
                Request.due_at,
            )
            if filters.assignee_id:
                query = query.where(Request.assignee_id == filters.assignee_id)
            if filters.status:
                query = query.where(Request.status == filters.status)
            query = query.order_by(Request.created_at.desc(), Request.id)
        else:
            row_type = EquipmentRow
            query = (
                query.add_columns(
                    Equipment.model.label("description"),
                    Equipment.quantity,
                    Equipment.condition,
                    Equipment.serial_number,
                )
                .where(Equipment.active)
                .order_by(
                    station.number, station.id, ReferenceValue.name, Equipment.model, Equipment.id
                )
            )
        if month := filters.month:
            start = datetime(month.year, month.month, 1, tzinfo=self.zone)
            end = datetime(
                month.year + month.month // 12, month.month % 12 + 1, 1, tzinfo=self.zone
            )
            query = query.where(timestamp >= start, timestamp < end)
        # One snapshot for the page, count, access scope and database timestamp.
        with Session(self.engine) as db:
            db.connection(execution_options={"isolation_level": "REPEATABLE READ"})
            counts = select(func.count(), func.now()).select_from(query.order_by(None).subquery())
            total, checked = db.execute(counts).one()
            rows = db.execute(query.offset(offset).limit(limit)).mappings()
            return ReportPage([row_type(**row) for row in rows], total, checked, self.zone.key)
