from uuid import UUID

from sqlalchemy import Boolean, CheckConstraint, ForeignKey, Index, String, UniqueConstraint, text
from sqlalchemy.orm import Mapped, mapped_column

from .base import Base, Tracked


class Role(Base):
    __tablename__ = "roles"
    code: Mapped[str] = mapped_column(String(20), primary_key=True)
    label: Mapped[str] = mapped_column(String(80))
    __table_args__ = (
        CheckConstraint("code IN ('specialist','manager','admin')", name="allowed_code"),
    )


class Permission(Base):
    __tablename__ = "permissions"
    code: Mapped[str] = mapped_column(String(80), primary_key=True)
    description: Mapped[str] = mapped_column(String(250))


class RolePermission(Base):
    __tablename__ = "role_permissions"
    role_code: Mapped[str] = mapped_column(ForeignKey("roles.code"), primary_key=True)
    permission_code: Mapped[str] = mapped_column(ForeignKey("permissions.code"), primary_key=True)


class User(Tracked, Base):
    __tablename__ = "users"
    identity_subject: Mapped[str] = mapped_column(String(255), unique=True)
    email: Mapped[str | None] = mapped_column(String(254))
    display_name: Mapped[str] = mapped_column(String(200))
    role_code: Mapped[str] = mapped_column(ForeignKey("roles.code"), index=True)
    status: Mapped[str] = mapped_column(String(20), server_default="pending")
    __table_args__ = (
        CheckConstraint("status IN ('pending','approved','rejected','disabled')", name="status"),
    )


class Management(Tracked, Base):
    __tablename__ = "managements"
    code: Mapped[str] = mapped_column(String(80), unique=True)
    name: Mapped[str] = mapped_column(String(200))
    manager_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))


class Department(Tracked, Base):
    __tablename__ = "departments"
    management_id: Mapped[UUID] = mapped_column(ForeignKey("managements.id"))
    code: Mapped[str] = mapped_column(String(80))
    name: Mapped[str] = mapped_column(String(200))
    manager_id: Mapped[UUID | None] = mapped_column(ForeignKey("users.id"))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (UniqueConstraint("management_id", "code"),)


class Crew(Tracked, Base):
    __tablename__ = "crews"
    department_id: Mapped[UUID] = mapped_column(ForeignKey("departments.id"))
    code: Mapped[str] = mapped_column(String(80))
    name: Mapped[str] = mapped_column(String(200))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (UniqueConstraint("department_id", "code"),)


class CrewMember(Tracked, Base):
    __tablename__ = "crew_members"
    crew_id: Mapped[UUID] = mapped_column(ForeignKey("crews.id"))
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"), index=True)
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
    __table_args__ = (UniqueConstraint("crew_id", "user_id"),)


class UserScope(Tracked, Base):
    __tablename__ = "user_scopes"
    user_id: Mapped[UUID] = mapped_column(ForeignKey("users.id"))
    management_id: Mapped[UUID | None] = mapped_column(ForeignKey("managements.id"))
    department_id: Mapped[UUID | None] = mapped_column(ForeignKey("departments.id"))
    __table_args__ = (
        CheckConstraint(
            "(management_id IS NOT NULL AND department_id IS NULL) OR "
            "(management_id IS NULL AND department_id IS NOT NULL)", name="one_scope"
        ),
        Index("uq_user_scope_management", "user_id", "management_id", unique=True,
              postgresql_where=text("management_id IS NOT NULL")),
        Index("uq_user_scope_department", "user_id", "department_id", unique=True,
              postgresql_where=text("department_id IS NOT NULL")),
    )


class Region(Tracked, Base):
    __tablename__ = "regions"
    code: Mapped[str] = mapped_column(String(80), unique=True)
    name: Mapped[str] = mapped_column(String(200))
    active: Mapped[bool] = mapped_column(Boolean, server_default=text("true"))
