from datetime import datetime
from uuid import UUID

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    DateTime,
    Float,
    ForeignKey,
    ForeignKeyConstraint,
    Index,
    String,
    UniqueConstraint,
    func,
    text,
)
from sqlalchemy.dialects.postgresql import ExcludeConstraint
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Tracked


class Station(Tracked, Base):
    __tablename__ = "stations"
    number: Mapped[str] = mapped_column(String(80), unique=True)
    name: Mapped[str] = mapped_column(String(200))
    address: Mapped[str | None] = mapped_column(String(500))
    latitude: Mapped[float | None] = mapped_column(Float)
    longitude: Mapped[float | None] = mapped_column(Float)
    region_id: Mapped[UUID] = mapped_column(ForeignKey("regions.id"), index=True)
    manager_contact: Mapped[str | None] = mapped_column(String(300))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (
        CheckConstraint(
            "(latitude IS NULL AND longitude IS NULL) OR "
            "(latitude IS NOT NULL AND longitude IS NOT NULL "
            "AND latitude BETWEEN -90 AND 90 AND longitude BETWEEN -180 AND 180)",
            name="coordinates",
        ),
        CheckConstraint(
            "(address IS NOT NULL AND length(trim(address)) > 0) OR latitude IS NOT NULL",
            name="location",
        ),
    )


class StationAssignment(Tracked, Base):
    __tablename__ = "station_assignments"
    station_id: Mapped[UUID] = mapped_column(ForeignKey("stations.id"))
    crew_id: Mapped[UUID] = mapped_column(ForeignKey("crews.id"), index=True)
    specialist_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"), index=True)
    starts_at: Mapped[datetime] = mapped_column(DateTime(timezone=True))
    ends_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    __table_args__ = (
        CheckConstraint("ends_at IS NULL OR ends_at > starts_at", name="period"),
        UniqueConstraint("id", "station_id"),
        ExcludeConstraint(
            ("station_id", "="),
            (func.tstzrange(starts_at, ends_at, "[)"), "&&"),
            using="gist", name="ex_station_assignment_overlap",
        ),
        Index("ix_assignment_station_start", "station_id", "starts_at"),
        Index("uq_assignment_open", "station_id", unique=True,
              postgresql_where=text("ends_at IS NULL")),
    )


def assignment_fk():
    return ForeignKeyConstraint(
        ["assignment_id", "station_id"],
        ["station_assignments.id", "station_assignments.station_id"],
        ondelete="RESTRICT",
    )
