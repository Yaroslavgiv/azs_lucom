"""Grant explicitly scoped read permissions only."""

import sqlalchemy as sa
from alembic import op

revision = "0003_organization_permissions"
down_revision = "0002_access_permissions"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
role_permissions = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))


def upgrade() -> None:
    op.bulk_insert(permissions, [
        {"code": "station.read", "description": "Закреплённые АЗС в своей области"},
        {"code": "organization.read", "description": "Бригады своей области"},
    ])
    op.bulk_insert(role_permissions, [
        {"role_code": role, "permission_code": code}
        for role, code in (
            ("specialist", "station.read"), ("manager", "station.read"),
            ("manager", "organization.read"),
        )
    ])


def downgrade() -> None:
    codes = ["station.read", "organization.read"]
    op.execute(role_permissions.delete().where(role_permissions.c.permission_code.in_(codes)))
    op.execute(permissions.delete().where(permissions.c.code.in_(codes)))
