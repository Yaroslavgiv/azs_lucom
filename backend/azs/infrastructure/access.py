from sqlalchemy import select
from sqlalchemy.engine import Engine
from sqlalchemy.orm import Session

from azs.application.access import VerifiedIdentity
from azs.domain.access import Principal
from azs.infrastructure.models import Department, Management, RolePermission, User, UserScope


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
            management_ids = frozenset()
            department_ids = frozenset()
            if user.role_code == "manager":
                management_ids = frozenset(session.scalars(
                    select(Management.id).join(
                        UserScope, UserScope.management_id == Management.id
                    ).where(UserScope.user_id == user.id, Management.active.is_(True))
                ))
                department_ids = frozenset(session.scalars(
                    select(Department.id).join(
                        UserScope, UserScope.department_id == Department.id
                    ).join(Management, Management.id == Department.management_id).where(
                        UserScope.user_id == user.id, Department.active.is_(True),
                        Management.active.is_(True),
                    )
                ))
            return Principal(
                user.id, user.role_code, frozenset(permissions), True,
                management_ids, department_ids,
            )
