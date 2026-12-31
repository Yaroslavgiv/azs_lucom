"""Equipment register and station-scoped history permissions."""

import sqlalchemy as sa
from alembic import op

revision = "0009_equipment"
down_revision = "0008_maintenance"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
grants = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))
codes = ["equipment.read", "equipment.write"]


def upgrade() -> None:
    op.bulk_insert(permissions, [{"code": code, "description": code} for code in codes])
    op.bulk_insert(
        grants,
        [
            {"role_code": "manager", "permission_code": "equipment.read"},
            *[{"role_code": "specialist", "permission_code": code} for code in codes],
        ],
    )
    op.create_index("ix_equipment_station_time", "equipment_history", ["station_id", "occurred_at"])


def downgrade() -> None:
    op.drop_index("ix_equipment_station_time", table_name="equipment_history")
    op.execute(grants.delete().where(grants.c.permission_code.in_(codes)))
    op.execute(permissions.delete().where(permissions.c.code.in_(codes)))
