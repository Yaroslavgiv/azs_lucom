from datetime import date, datetime
from uuid import UUID

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    DateTime,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Identity, Tracked
from .stations import assignment_fk


class Request(Tracked, Base):
    __tablename__ = "requests"
    number: Mapped[str | None] = mapped_column(String(100), unique=True)
    station_id: Mapped[UUID] = mapped_column(ForeignKey("stations.id"))
    assignment_id: Mapped[UUID | None]
    assignee_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    category_id: Mapped[UUID] = mapped_column(ForeignKey("reference_values.id"))
    contract_rule_id: Mapped[UUID | None] = mapped_column(ForeignKey("contract_rules.id"))
    description: Mapped[str] = mapped_column(Text)
    result: Mapped[str | None] = mapped_column(Text)
    status: Mapped[str] = mapped_column(String(24), server_default="new")
    critical: Mapped[bool] = mapped_column(Boolean, server_default=text("false"))
    due_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    started_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    closed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    __table_args__ = (
        assignment_fk(),
        UniqueConstraint("id", "station_id"),
        CheckConstraint(
            "status IN ('new','in_progress','review','returned','closed','cancelled','assignment_exception')",
            name="status",
        ),
        CheckConstraint(
            "(status IN ('closed','cancelled') AND closed_at IS NOT NULL) OR "
            "(status NOT IN ('closed','cancelled') AND closed_at IS NULL)", name="closed"
        ),
        CheckConstraint("assignee_id IS NULL OR assignment_id IS NOT NULL", name="assigned"),
        Index("ix_request_station_status", "station_id", "status"),
        Index("ix_request_assignee_status", "assignee_id", "status"),
        Index("ix_request_open_due", "due_at",
              postgresql_where=text("status NOT IN ('closed','cancelled')")),
    )


class RequestStatusHistory(Identity, Base):
    __tablename__ = "request_status_history"
    request_id: Mapped[UUID] = mapped_column(ForeignKey("requests.id"))
    actor_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    previous_status: Mapped[str | None] = mapped_column(String(24))
    new_status: Mapped[str] = mapped_column(String(24))
    reason: Mapped[str | None] = mapped_column(Text)
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
    __table_args__ = (
        CheckConstraint(
            "new_status IN ('new','in_progress','review','returned','closed','cancelled','assignment_exception') "
            "AND (previous_status IS NULL OR previous_status IN "
            "('new','in_progress','review','returned','closed','cancelled','assignment_exception'))", name="status"
        ),
        Index("ix_request_history_time", "request_id", "occurred_at"),
    )


class RequestCommand(Base):
    __tablename__ = "request_commands"
    id: Mapped[UUID] = mapped_column(primary_key=True)
    actor_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    request_id: Mapped[UUID] = mapped_column(ForeignKey("requests.id"), index=True)
    payload_hash: Mapped[str] = mapped_column(String(64))
    created_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )


class Maintenance(Tracked, Base):
    __tablename__ = "maintenance"
    station_id: Mapped[UUID] = mapped_column(ForeignKey("stations.id"))
    assignment_id: Mapped[UUID | None]
    assignee_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    period_month: Mapped[date] = mapped_column(Date)
    status: Mapped[str] = mapped_column(String(20), server_default="pending")
    completed_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    completed_by: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    __table_args__ = (
        assignment_fk(),
        UniqueConstraint("station_id", "period_month"),
        UniqueConstraint("id", "station_id"),
        CheckConstraint("EXTRACT(DAY FROM period_month) = 1", name="month_start"),
        CheckConstraint("status IN ('pending','completed','overdue')", name="status"),
        CheckConstraint(
            "(status = 'completed' AND completed_at IS NOT NULL AND completed_by IS NOT NULL) "
            "OR (status <> 'completed' AND completed_at IS NULL AND completed_by IS NULL)",
            name="completion",
        ),
        CheckConstraint("assignee_id IS NULL OR assignment_id IS NOT NULL", name="assigned"),
        Index("ix_maintenance_month_status", "period_month", "status"),
        Index("ix_maintenance_assignee_month", "assignee_id", "period_month"),
    )


class Comment(Tracked, Base):
    __tablename__ = "comments"
    request_id: Mapped[UUID | None] = mapped_column(ForeignKey("requests.id"))
    maintenance_id: Mapped[UUID | None] = mapped_column(ForeignKey("maintenance.id"))
    author_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    purpose: Mapped[str] = mapped_column(String(80))
    body: Mapped[str] = mapped_column(Text)
    __table_args__ = (
        CheckConstraint(
            "(request_id IS NOT NULL AND maintenance_id IS NULL) OR "
            "(request_id IS NULL AND maintenance_id IS NOT NULL)", name="one_parent",
        ),
        CheckConstraint("length(trim(body)) > 0", name="body"),
        Index("ix_comment_request_created", "request_id", "created_at"),
        Index("ix_comment_maintenance_created", "maintenance_id", "created_at"),
    )


class Equipment(Tracked, Base):
    __tablename__ = "equipment"
    station_id: Mapped[UUID] = mapped_column(ForeignKey("stations.id"))
    category_id: Mapped[UUID] = mapped_column(ForeignKey("reference_values.id"))
    model: Mapped[str] = mapped_column(String(250))
    quantity: Mapped[int] = mapped_column(Integer)
    serial_number: Mapped[str | None] = mapped_column(String(200))
    condition: Mapped[str | None] = mapped_column(String(80))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (
        UniqueConstraint("id", "station_id"),
        CheckConstraint("quantity > 0", name="quantity"),
        Index("ix_equipment_station_category", "station_id", "category_id"),
    )


class EquipmentHistory(Identity, Base):
    __tablename__ = "equipment_history"
    equipment_id: Mapped[UUID]
    station_id: Mapped[UUID] = mapped_column(ForeignKey("stations.id"))
    request_id: Mapped[UUID | None]
    maintenance_id: Mapped[UUID | None]
    actor_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    event_type: Mapped[str] = mapped_column(String(20))
    details: Mapped[dict] = mapped_column(JSONB)
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
    __table_args__ = (
        ForeignKeyConstraint(["equipment_id", "station_id"], ["equipment.id", "equipment.station_id"]),
        ForeignKeyConstraint(["request_id", "station_id"], ["requests.id", "requests.station_id"]),
        ForeignKeyConstraint(
            ["maintenance_id", "station_id"], ["maintenance.id", "maintenance.station_id"]
        ),
        CheckConstraint(
            "event_type IN ('maintenance','fault','replacement','change')", name="event_type"
        ),
        Index("ix_equipment_history_time", "equipment_id", "occurred_at"),
        Index("ix_equipment_station_time", "station_id", "occurred_at"),
    )
