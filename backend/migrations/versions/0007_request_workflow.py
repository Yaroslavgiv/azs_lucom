"""Add auditable request exceptions and idempotent command receipts."""

import sqlalchemy as sa
from alembic import op

revision = "0007_request_workflow"
down_revision = "0006_station_permissions"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
role_permissions = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))
states = "'new','in_progress','review','returned','closed','cancelled'"


def _checks(allow_exception: bool) -> None:
    values = states + (",'assignment_exception'" if allow_exception else "")
    op.drop_constraint(op.f("ck_requests_status"), "requests", type_="check")
    op.create_check_constraint(op.f("ck_requests_status"), "requests", f"status IN ({values})")
    op.drop_constraint(op.f("ck_request_status_history_status"), "request_status_history", type_="check")
    op.create_check_constraint(
        op.f("ck_request_status_history_status"), "request_status_history",
        f"new_status IN ({values}) AND (previous_status IS NULL OR previous_status IN ({values}))",
    )


def upgrade() -> None:
    _checks(True)
    op.create_table(
        "request_commands",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("actor_id", sa.Uuid(), sa.ForeignKey("users.id"), nullable=False),
        sa.Column("request_id", sa.Uuid(), sa.ForeignKey("requests.id"), nullable=False),
        sa.Column("payload_hash", sa.String(64), nullable=False),
        sa.Column("created_at", sa.DateTime(timezone=True), server_default=sa.func.now(), nullable=False),
    )
    op.create_index("ix_request_commands_request_id", "request_commands", ["request_id"])
    codes = ["request.read", "request.create", "request.act"]
    op.bulk_insert(permissions, [{"code": code, "description": code} for code in codes])
    op.bulk_insert(role_permissions, [
        {"role_code": role, "permission_code": code}
        for role in ["specialist", "manager"] for code in codes
    ])


def downgrade() -> None:
    # Never silently translate exception history into incorrect states.
    if op.get_bind().execute(sa.text(
        "SELECT EXISTS(SELECT 1 FROM requests WHERE status='assignment_exception') "
        "OR EXISTS(SELECT 1 FROM request_status_history WHERE "
        "new_status='assignment_exception' OR previous_status='assignment_exception')"
    )).scalar_one():
        raise RuntimeError("Cannot downgrade while assignment exception history exists")
    codes = ["request.read", "request.create", "request.act"]
    op.execute(role_permissions.delete().where(role_permissions.c.permission_code.in_(codes)))
    op.execute(permissions.delete().where(permissions.c.code.in_(codes)))
    op.drop_table("request_commands")
    _checks(False)
