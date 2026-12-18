"""Initial PostgreSQL schema, frozen independently of live ORM models."""

from alembic import op
from sqlalchemy import text

from migrations.schema_v1 import Base, Role

revision = "0001_initial"
down_revision = None
branch_labels = None
depends_on = None


def upgrade() -> None:
    op.execute("CREATE EXTENSION IF NOT EXISTS btree_gist")
    bind = op.get_bind()
    Base.metadata.create_all(bind, checkfirst=False)
    op.bulk_insert(Role.__table__, [
        {"code": "specialist", "label": "Специалист"},
        {"code": "manager", "label": "Руководитель"},
        {"code": "admin", "label": "Администратор"},
    ])
    for table in Base.metadata.tables.values():
        if "version" in table.c:
            op.execute(text(
                f"ALTER TABLE {table.name} ADD CONSTRAINT ck_{table.name}_positive_version "
                "CHECK (version > 0)"
            ))


def downgrade() -> None:
    # Destructive: never run on an operational database without a verified backup.
    Base.metadata.drop_all(op.get_bind(), checkfirst=False)
    # btree_gist may be shared by other applications; do not remove it.
