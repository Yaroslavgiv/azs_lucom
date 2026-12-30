"""Restrict maintenance completion to specialists."""

import sqlalchemy as sa
from alembic import op

revision = "0008_maintenance"
down_revision = "0007_request_workflow"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
grants = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))
codes = ["maintenance.read", "maintenance.complete"]


def upgrade() -> None:
    op.bulk_insert(permissions, [{"code": code, "description": code} for code in codes])
    op.bulk_insert(
        grants,
        [
            {"role_code": "manager", "permission_code": "maintenance.read"},
            *[{"role_code": "specialist", "permission_code": code} for code in codes],
        ],
    )


def downgrade() -> None:
    op.execute(grants.delete().where(grants.c.permission_code.in_(codes)))
    op.execute(permissions.delete().where(permissions.c.code.in_(codes)))
