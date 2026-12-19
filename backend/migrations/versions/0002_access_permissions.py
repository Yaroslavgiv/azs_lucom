"""Seed only confirmed permissions for available access endpoints."""

import sqlalchemy as sa
from alembic import op

revision = "0002_access_permissions"
down_revision = "0001_initial"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
role_permissions = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))


def upgrade() -> None:
    op.bulk_insert(permissions, [{"code": "profile.read", "description": "Свой профиль"}])
    op.bulk_insert(role_permissions, [
        {"role_code": role, "permission_code": "profile.read"}
        for role in ("specialist", "manager", "admin")
    ])


def downgrade() -> None:
    op.execute(role_permissions.delete().where(role_permissions.c.permission_code == "profile.read"))
    op.execute(permissions.delete().where(permissions.c.code == "profile.read"))
