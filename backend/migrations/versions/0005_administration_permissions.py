"""Grant audited administration and read-only references."""

import sqlalchemy as sa
from alembic import op

revision = "0005_administration_permissions"
down_revision = "0004_assignment_permissions"
branch_labels = None
depends_on = None

permissions = sa.table("permissions", sa.column("code"), sa.column("description"))
role_permissions = sa.table("role_permissions", sa.column("role_code"), sa.column("permission_code"))


def upgrade() -> None:
    op.bulk_insert(permissions, [
        {"code": "user.manage", "description": "Управление доступом пользователей"},
        {"code": "reference.read", "description": "Просмотр действующих справочников"},
        {"code": "reference.manage", "description": "Версионирование и архив справочников"},
    ])
    op.bulk_insert(role_permissions, [
        {"role_code": role, "permission_code": code}
        for role, code in (
            ("specialist", "reference.read"), ("manager", "reference.read"),
            ("admin", "reference.read"), ("admin", "user.manage"), ("admin", "reference.manage"),
        )
    ])


def downgrade() -> None:
    codes = ["user.manage", "reference.read", "reference.manage"]
    op.execute(role_permissions.delete().where(role_permissions.c.permission_code.in_(codes)))
    op.execute(permissions.delete().where(permissions.c.code.in_(codes)))
