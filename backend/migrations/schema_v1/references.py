from datetime import date
from uuid import UUID

from sqlalchemy import (
    Boolean,
    CheckConstraint,
    Date,
    ForeignKey,
    Integer,
    String,
    UniqueConstraint,
    text,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Tracked


class ReferenceValue(Tracked, Base):
    __tablename__ = "reference_values"
    kind: Mapped[str] = mapped_column(String(80))
    code: Mapped[str] = mapped_column(String(100))
    name: Mapped[str] = mapped_column(String(250))
    revision: Mapped[int] = mapped_column(Integer, server_default="1")
    sort_order: Mapped[int] = mapped_column(Integer, server_default="0")
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (
        UniqueConstraint("kind", "code", "revision"),
        CheckConstraint("revision > 0", name="revision"),
    )


class ContractRule(Tracked, Base):
    __tablename__ = "contract_rules"
    category_id: Mapped[UUID] = mapped_column(ForeignKey("reference_values.id"))
    contract_version: Mapped[str] = mapped_column(String(100))
    duration_minutes: Mapped[int] = mapped_column(Integer)
    calendar: Mapped[dict] = mapped_column(JSONB)
    condition: Mapped[dict] = mapped_column(JSONB, server_default=text("'{}'::jsonb"))
    effective_from: Mapped[date] = mapped_column(Date)
    effective_to: Mapped[date | None] = mapped_column(Date)
    __table_args__ = (
        UniqueConstraint("category_id", "contract_version", "effective_from"),
        CheckConstraint("duration_minutes > 0", name="duration"),
        CheckConstraint("effective_to IS NULL OR effective_to > effective_from", name="period"),
    )
