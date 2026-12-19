from sqlalchemy import select
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.access import VerifiedIdentity
from azs.domain.access import Principal
from azs.infrastructure.models import RolePermission, User


class SqlAlchemyPrincipalRepository:
    def __init__(self, engine: Engine, issuer: str) -> None:
        self._engine = engine
        self._issuer = issuer

    def find(self, identity: VerifiedIdentity) -> Principal | None:
        if identity.issuer != self._issuer:
            return None
        with Session(self._engine) as session:
            user = session.scalar(
                select(User).where(User.identity_subject == identity.subject)
            )
            if user is None or user.status != "approved":
                return None
            permissions = session.scalars(
                select(RolePermission.permission_code).where(
                    RolePermission.role_code == user.role_code
                )
            ).all()
            return Principal(user.id, user.role_code, frozenset(permissions), True)
