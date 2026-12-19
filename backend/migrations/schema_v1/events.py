from datetime import datetime
from uuid import UUID

from sqlalchemy import (
    BigInteger,
    CheckConstraint,
    DateTime,
    ForeignKey,
    Index,
    Integer,
    String,
    Text,
    UniqueConstraint,
    func,
)
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Identity, Tracked


class AuditEvent(Identity, Base):
    __tablename__ = "audit_events"
    actor_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    entity_type: Mapped[str] = mapped_column(String(80))
    entity_id: Mapped[UUID | None]
    action: Mapped[str] = mapped_column(String(80))
    old_values: Mapped[dict | None] = mapped_column(JSONB)
    new_values: Mapped[dict | None] = mapped_column(JSONB)
    description: Mapped[str | None] = mapped_column(Text)
    correlation_id: Mapped[UUID | None]
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
    __table_args__ = (
        Index("ix_audit_entity_time", "entity_type", "entity_id", "occurred_at"),
        Index("ix_audit_actor_time", "actor_id", "occurred_at"),
    )


class Notification(Tracked, Base):
    __tablename__ = "notifications"
    recipient_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    request_id: Mapped[UUID | None] = mapped_column(ForeignKey("requests.id"))
    maintenance_id: Mapped[UUID | None] = mapped_column(ForeignKey("maintenance.id"))
    station_id: Mapped[UUID | None] = mapped_column(ForeignKey("stations.id"))
    event_type: Mapped[str] = mapped_column(String(80))
    dedup_key: Mapped[str] = mapped_column(String(250))
    status: Mapped[str] = mapped_column(String(20), server_default="pending")
    delivered_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    read_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    __table_args__ = (
        UniqueConstraint("recipient_id", "dedup_key"),
        CheckConstraint("status IN ('pending','delivered','failed')", name="status"),
        Index("ix_notification_recipient_status", "recipient_id", "status"),
    )


class SyncOperation(Tracked, Base):
    __tablename__ = "sync_operations"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    device_id: Mapped[UUID]
    entity_type: Mapped[str] = mapped_column(String(80))
    entity_id: Mapped[UUID]
    operation: Mapped[str] = mapped_column(String(20))
    base_version: Mapped[int | None] = mapped_column(Integer)
    payload: Mapped[dict] = mapped_column(JSONB)
    payload_hash: Mapped[str] = mapped_column(String(64))
    result: Mapped[dict | None] = mapped_column(JSONB)
    status: Mapped[str] = mapped_column(String(20), server_default="pending")
    attempts: Mapped[int] = mapped_column(Integer, server_default="0")
    next_retry_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    error_code: Mapped[str | None] = mapped_column(String(80))
    __table_args__ = (
        CheckConstraint("operation IN ('create','update','command','archive')", name="operation"),
        CheckConstraint(
            "status IN ('pending','sending','acked','retry','conflict','failed')", name="status"
        ),
        CheckConstraint("attempts >= 0 AND (base_version IS NULL OR base_version > 0)", name="counts"),
        Index("ix_sync_user_status_retry", "user_id", "status", "next_retry_at"),
    )


class SyncDependency(Base):
    __tablename__ = "sync_dependencies"
    operation_id: Mapped[UUID] = mapped_column(ForeignKey("sync_operations.id"), primary_key=True)
    depends_on_id: Mapped[UUID] = mapped_column(ForeignKey("sync_operations.id"), primary_key=True)
    __table_args__ = (
        CheckConstraint("operation_id <> depends_on_id", name="not_self"),
    )


class SyncConflict(Tracked, Base):
    __tablename__ = "sync_conflicts"
    operation_id: Mapped[UUID] = mapped_column(ForeignKey("sync_operations.id"), unique=True)
    server_version: Mapped[int] = mapped_column(Integer)
    local_payload: Mapped[dict] = mapped_column(JSONB)
    server_payload: Mapped[dict] = mapped_column(JSONB)
    resolution: Mapped[dict | None] = mapped_column(JSONB)
    resolved_at: Mapped[datetime | None] = mapped_column(DateTime(timezone=True))
    __table_args__ = (
        CheckConstraint("server_version > 0", name="server_version"),
    )


class ChangeFeed(Identity, Base):
    __tablename__ = "change_feed"
    sequence: Mapped[int] = mapped_column(BigInteger, unique=True, nullable=False)
    entity_type: Mapped[str] = mapped_column(String(80))
    entity_id: Mapped[UUID]
    entity_version: Mapped[int] = mapped_column(Integer)
    operation: Mapped[str] = mapped_column(String(20))
    occurred_at: Mapped[datetime] = mapped_column(
        DateTime(timezone=True), server_default=func.now()
    )
    __table_args__ = (
        CheckConstraint("entity_version > 0", name="entity_version"),
        CheckConstraint("operation IN ('upsert','archive')", name="operation"),
    )


class IntegrationEvent(Tracked, Base):
    __tablename__ = "integration_events"
    source: Mapped[str] = mapped_column(String(100))
    external_event_id: Mapped[str] = mapped_column(String(255))
    request_id: Mapped[UUID | None] = mapped_column(ForeignKey("requests.id"))
    payload: Mapped[dict] = mapped_column(JSONB)
    status: Mapped[str] = mapped_column(String(20), server_default="pending")
    attempts: Mapped[int] = mapped_column(Integer, server_default="0")
    __table_args__ = (
        UniqueConstraint("source", "external_event_id"),
        CheckConstraint("status IN ('pending','processed','failed')", name="status"),
        CheckConstraint("attempts >= 0", name="attempts"),
    )


class ExternalRequestIdentity(Identity, Base):
    __tablename__ = "external_request_identities"
    source: Mapped[str] = mapped_column(String(100))
    external_id: Mapped[str] = mapped_column(String(255))
    request_id: Mapped[UUID] = mapped_column(ForeignKey("requests.id"), index=True)
    __table_args__ = (UniqueConstraint("source", "external_id"),)


class LegacyIdentity(Identity, Base):
    __tablename__ = "legacy_identities"
    source_namespace: Mapped[str] = mapped_column(String(200))
    entity_type: Mapped[str] = mapped_column(String(80))
    legacy_key: Mapped[str] = mapped_column(String(255))
    target_id: Mapped[UUID]
    __table_args__ = (
        UniqueConstraint("source_namespace", "entity_type", "legacy_key"),
        Index("ix_legacy_target", "entity_type", "target_id"),
    )
