"""Grant scoped station management only to managers."""

import sqlalchemy as sa
from alembic import op

revision = "0006_station_permissions"
down_revision = "0005_administration_permissions"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
role_permissions = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))


def upgrade() -> None:
    op.bulk_insert(permissions, [
        {"code": "station.manage", "description": "Управление АЗС в своей области"}
    ])
    op.bulk_insert(role_permissions, [
        {"role_code": "manager", "permission_code": "station.manage"}
    ])


def downgrade() -> None:
    op.execute(role_permissions.delete().where(
        role_permissions.c.permission_code == "station.manage"
    ))
    op.execute(permissions.delete().where(permissions.c.code == "station.manage"))
