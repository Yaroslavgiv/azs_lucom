"""Initial PostgreSQL schema, frozen independently of live ORM models."""

from alembic import op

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


def downgrade() -> None:
    # Destructive: never run on an operational database without a verified backup.
    Base.metadata.drop_all(op.get_bind(), checkfirst=False)
    # btree_gist may be shared by other applications; do not remove it.
